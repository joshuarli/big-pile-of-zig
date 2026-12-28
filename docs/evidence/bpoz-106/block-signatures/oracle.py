#!/usr/bin/env python3
"""Generate byte-exact sparse *regular-file* fixtures and invoke pinned b293.

No block devices, mount, partition writers, or privilege. Python is a test
oracle only, not a production dependency. Output is an ordinary Zig fixture
include with Rust's read-only observations and a separate JSON receipt.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import zlib

PIN = "4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f"

def patch(offset, data):
    return (offset, bytes(data))

def word(offset, value, size=4):
    return patch(offset, int(value).to_bytes(size, "little"))

def boot(fat=None, partition=False, status=0):
    data = bytearray(512)
    data[510:512] = b"\x55\xaa"
    if fat:
        struct.pack_into("<H", data, 11, 512)
        data[13] = 1
        struct.pack_into("<H", data, 14, 32)
        data[16] = 2
        off = 82 if fat == b"FAT32   " else 54
        data[off:off+8] = fat
    if partition:
        data[446] = status
        data[450] = 0xee
        struct.pack_into("<II", data, 454, 1, 255)
    return data

def gpt_header(lba, alternate, array_lba, crc, *, sector=512, sectors=256, **overrides):
    fields = {
        "version": 0x00010000, "header_size": 92, "reserved": 0,
        "claimed_lba": lba, "alternate": alternate, "first": 34,
        "last": sectors-34, "entries_lba": array_lba,
        "count": 32, "entry_size": 128, "entries_crc": crc,
    }
    fields.update(overrides)
    b = bytearray(92)
    b[:8] = b"EFI PART"
    struct.pack_into("<IIIIQQQQ16sQIII", b, 8,
                     fields["version"], fields["header_size"], 0, fields["reserved"],
                     fields["claimed_lba"], fields["alternate"], fields["first"],
                     fields["last"], b"\x11"*16, fields["entries_lba"],
                     fields["count"], fields["entry_size"], fields["entries_crc"])
    # For deliberately oversized headers the full sector is not supplied:
    # invalid size must be rejected before CRC. All valid-sized controls
    # recompute independently, so malformed field behavior cannot hide
    # behind a stale checksum.
    actual_header = bytes(b) + bytes(sector-len(b))
    struct.pack_into("<I", b, 16, zlib.crc32(actual_header[:fields["header_size"]]))
    return b

def cases():
    yield "empty", 0, []
    yield "single-byte", 1, [patch(0, b"X")]
    for name, at, magic in [
        ("xfs", 0, b"XFSB"), ("squashfs", 0, b"hsqs"),
        ("ext2", 1080, b"\x53\xef"), ("iso9660", 32769, b"CD001"),
        ("btrfs-first", 65600, b"_BHRfS_M"),
        ("btrfs-second", 64*1024*1024+64, b"_BHRfS_M"),
        ("btrfs-third", 256*1024*1024*1024+64, b"_BHRfS_M"),
        *[(f"swap-{page}-{tag}", page-10, magic)
          for page in (4096,8192,16384,32768,65536)
          for tag,magic in (("new",b"SWAPSPACE2"),("old",b"SWAP-SPACE"))],
    ]:
        yield name, at+len(magic), [patch(at,magic)]
        yield name+"-truncated", at+len(magic)-1, [patch(at,magic[:-1])]
    for tag, offset, bits in [("ext3",1116,4),("ext4-incompat",1120,0x40),
                              ("ext4-incompat-alt",1120,0x80),("ext4-ro",1124,8),
                              ("ext4-ro-alt",1124,0x20),("ext-unrelated",1116,2)]:
        yield tag,1136,[patch(1080,b"\x53\xef"),word(offset,bits)]
    yield "ext4-wins-over-ext3",1136,[patch(1080,b"\x53\xef"),word(1116,4),word(1120,0x40)]
    yield "ext-feature-partial",1125,[patch(1080,b"\x53\xef"),word(1120,0x40)]
    yield "bare-mbr-magic",512,[patch(510,b"\x55\xaa")]
    yield "bare-gpt-magic",1024,[patch(512,b"EFI PART")]
    yield "mbr-valid",512,[patch(0,boot(partition=True))]
    yield "mbr-active",512,[patch(0,boot(partition=True,status=0x80))]
    yield "mbr-invalid-status",512,[patch(0,boot(partition=True,status=1))]
    for name, off, size in [("type",450,1),("start",454,4),("length",458,4)]:
        yield "mbr-zero-"+name,512,[patch(0,boot(partition=True)),patch(off,bytes(size))]
    for magic in (b"FAT12   ",b"FAT16   ",b"FAT32   "):
        yield magic.decode().strip(),512,[patch(0,boot(fat=magic))]
    for name, off, data in [
        ("bpb-sector",11,b"\x01\x01"),("bpb-sector-small",11,b"\x00\x01"),
        ("bpb-cluster",13,b"\x03"),("bpb-reserved",14,b"\x00\x00"),
        ("bpb-fats",16,b"\x00"),("missing-magic",510,b"\x00\x00"),
        ("trailing-label",89,b"!"),
    ]:
        yield "fat-invalid-"+name,512,[patch(0,boot(fat=b"FAT32   ")),patch(off,data)]
    yield "fat-truncated",511,[patch(0,boot(fat=b"FAT32   ")[:-1])]
    yield "fat-with-partition",512,[patch(0,boot(fat=b"FAT16   ",partition=True))]
    yield "both-fat-labels",512,[patch(0,boot(fat=b"FAT12   ")),patch(82,b"FAT32   ")]
    yield "many-sorted",65608,[patch(0,boot(partition=True)),patch(0,b"XFSB"),
        patch(1080,b"\x53\xef"),patch(1120,b"\x80"),patch(4086,b"SWAPSPACE2"),
        patch(8192-10,b"SWAP-SPACE"),patch(32769,b"CD001"),patch(65600,b"_BHRfS_M")]
    # Nonzero bytes in independent primary and backup arrays. Both CRCs are
    # over the complete arrays, not just the supplied sparse patches.
    size = 256*512
    entries = b"owned" + bytes(4096-5)
    crc = zlib.crc32(entries)
    primary = gpt_header(1,255,2,crc)
    backup = gpt_header(255,1,247,crc)
    both = [patch(0,boot(partition=True)),patch(512,primary),patch(1024,b"owned"),
            patch(247*512,b"owned"),patch(255*512,backup)]
    yield "gpt-primary-and-backup",size,both
    yield "gpt-primary-array-corrupt",size,both+[patch(1024,b"!")]
    yield "gpt-backup-array-corrupt",size,both+[patch(247*512,b"!")]
    yield "gpt-primary-checksum-corrupt",size,both+[patch(512+16,b"!")]
    yield "gpt-backup-checksum-corrupt",size,both+[patch(255*512+16,b"!")]
    yield "gpt-tail-byte-not-sector",size+1,both
    yield "gpt-truncated-backup-sector",size-1,[p for p in both if p[0]+len(p[1])<=size-1]
    for name, overrides in [
        ("version",{"version":0x00020000}),("small-header",{"header_size":91}),
        ("large-header",{"header_size":513}),("reserved",{"reserved":1}),
        ("claimed-lba",{"claimed_lba":2}),("alternate-zero",{"alternate":0}),
        ("alternate-self",{"alternate":1}),("alternate-outside",{"alternate":256}),
        ("first-reserved",{"first":1}),("reversed",{"first":223,"last":222}),
        ("last-outside",{"last":256}),("count-zero",{"count":0}),
        ("small-entry",{"entry_size":96}),("entry-multiple",{"entry_size":129}),
        ("entry-power",{"entry_size":384}),("entry-offset-overflow",{"entries_lba":2**64-1}),
        ("entry-range",{"entries_lba":255}),("entry-end-overflow",{"entries_lba":2**55-1}),
        ("array-crc",{"entries_crc":crc^1}),
    ]:
        fields = dict(overrides)
        alt = fields.pop("alternate",255)
        yield "gpt-invalid-"+name,size,both+[patch(512,gpt_header(1,alt,2,crc,**fields))]

def compact_patches(patches):
    # Normalize ordered overlays to nonzero runs. A sparse zero-filled file
    # then has precisely the same bytes, without repeating 512-byte boot
    # sectors or GPT headers as mostly-zero source literals.
    nonzero = {}
    for offset, data in patches:
        for index, byte in enumerate(data, offset):
            if byte:
                nonzero[index] = byte
            else:
                nonzero.pop(index, None)
    runs = []
    for offset, byte in sorted(nonzero.items()):
        if runs and runs[-1][0] + len(runs[-1][1]) == offset:
            runs[-1][1].append(byte)
        else:
            runs.append((offset, bytearray([byte])))
    return [(offset, bytes(data)) for offset, data in runs]


def geometry_controls():
    # This is an independent pure model control, NOT a real 4 KiB block
    # device oracle. The pinned XSH regular-file arm always uses 512 bytes.
    sector, sectors = 4096, 256
    size = sector * sectors
    entries = b"owned" + bytes(4096-5)
    crc = zlib.crc32(entries)
    primary = gpt_header(1,255,2,crc,sector=sector,sectors=sectors)
    backup = gpt_header(255,1,254,crc,sector=sector,sectors=sectors)
    both = [patch(0,boot(partition=True)),patch(sector,primary),patch(2*sector,b"owned"),
            patch(254*sector,b"owned"),patch(255*sector,backup)]
    dos = dict(offset=510,type="dos",kind="partition-table",magic="55aa")
    first = dict(offset=sector,type="gpt",kind="partition-table",magic=b"EFI PART".hex())
    last = dict(offset=255*sector,type="gpt",kind="partition-table",magic=b"EFI PART".hex())
    for name, patches, expected in (
        ("4k-both",both,[dos,first,last]),
        ("4k-primary-array-corrupt",both+[patch(2*sector,b"!")],[dos,last]),
        ("4k-backup-array-corrupt",both+[patch(254*sector,b"!")],[dos,first]),
    ):
        yield dict(name=name,size=size,sector=sector,
                   patches=[dict(offset=offset,hex=data.hex()) for offset,data in compact_patches(patches)],
                   expected=expected)
    yield dict(name="4k-truncated-last-sector",size=size-1,sector=sector,
               patches=[dict(offset=offset,hex=data.hex()) for offset,data in compact_patches(both)],
               expected=[dos])


def zig_quote(data):
    return '"' + ''.join(chr(b) if 32<=b<127 and b not in (34,92) else f'\\x{b:02x}' for b in data) + '"'

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference",type=Path)
    parser.add_argument("fixture",type=Path)
    parser.add_argument("receipt",type=Path)
    args=parser.parse_args()
    with args.reference.open("rb") as f:
        assert hashlib.file_digest(f,"sha256").hexdigest()==PIN
    rows=[]
    # A separate tiny allowlisted harness query, with no write operation.
    query='''let found = linux.block_signatures(fp"{args[0]}")?
print codec.encode("json", [{offset: item.offset, type: item.type, kind: item.kind, magic: item.magic.hex()} for item in found])?
'''
    with tempfile.TemporaryDirectory(prefix="bpoz106-signature-oracle-") as temp:
        directory=Path(temp)
        program=directory/"query.xsh"
        program.write_text(query)
        image=directory/"owned-fixture"
        for name,size,patches in cases():
            patches = compact_patches(patches)
            with image.open("wb") as handle:
                handle.truncate(size)
                for offset,data in patches:
                    assert offset+len(data)<=size,(name,offset,size)
                    handle.seek(offset)
                    handle.write(data)
            info=image.stat()
            assert info.st_size==size
            assert info.st_blocks*512<=65536,(name,info.st_blocks)
            result=subprocess.run([str(args.reference.resolve()),str(program),str(image)],
                                  text=True,capture_output=True,timeout=10,check=False)
            if result.returncode or result.stderr:
                raise RuntimeError((name,result.returncode,result.stdout,result.stderr))
            observations=json.loads(result.stdout)
            assert sorted(v["offset"] for v in observations)==[v["offset"] for v in observations]
            assert len(set(v["offset"] for v in observations))==len(observations)
            rows.append(dict(name=name, size=size, allocated_bytes=info.st_blocks*512,
                patches=[dict(offset=offset,hex=data.hex()) for offset,data in patches], expected=observations))
    geometry=list(geometry_controls())
    args.receipt.write_text(json.dumps(dict(schema=1,pin=PIN,rows=rows,geometry_model_controls=geometry),indent=2)+"\n")
    lines=["//! Generated from the exact published b293 regular-file signature oracle.",
        "//! The separately named 4 KiB controls are pure model fixtures, not a device result.",
        "pub const Patch = struct { offset: u64, bytes: []const u8 };",
        "pub const Observation = struct { offset: u64, filesystem: []const u8, kind: []const u8, magic: []const u8 };",
        "pub const Case = struct { name: []const u8, size: u64, sector_size: u16 = 512, patches: []const Patch, expected: []const Observation };"]
    for name, group in (("cases", rows), ("geometry_cases", geometry)):
        lines.append(f"pub const {name} = [_]Case{{")
        for r in group:
            lines.append(f'    .{{ .name = "{r["name"]}", .size = {r["size"]}, .sector_size = {r.get("sector",512)}, .patches = &.{{')
            for p in r["patches"]:
                lines.append(f'        .{{ .offset = {p["offset"]}, .bytes = {zig_quote(bytes.fromhex(p["hex"]))} }},')
            lines.append("    }, .expected = &.{")
            for o in r["expected"]:
                lines.append(f'        .{{ .offset = {o["offset"]}, .filesystem = "{o["type"]}", .kind = "{o["kind"]}", .magic = {zig_quote(bytes.fromhex(o["magic"]))} }},')
            lines.append("    } },")
        lines.append("};")
    args.fixture.write_text("\n".join(lines)+"\n")
    print(f"{len(rows)} actual regular-file oracle cases; max allocated bytes {max(r['allocated_bytes'] for r in rows)}")


if __name__=="__main__":
    main()
