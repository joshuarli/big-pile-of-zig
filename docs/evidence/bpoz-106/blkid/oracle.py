#!/usr/bin/env python3
"""Actual pinned b293 linux.blkid oracle on owned sparse regular files only."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import stat
import subprocess
import tempfile

PIN = "4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f"
PAGE = os.sysconf("SC_PAGE_SIZE")
UUID = bytes(range(1, 17))
def patch(offset, data):
    return (offset, bytes(data))
def u32(offset, n):
    return patch(offset, n.to_bytes(4, "little"))
def xfs(label=b"  lab  \0", uuid=UUID):
    return [patch(0,b"XFSB"), patch(0x20,uuid),patch(0x6c,label)]
def ext(compat=0, incompat=0, ro=0, label=b"ext \0", uuid=UUID):
    return [patch(1024+0x38,b"\x53\xef"),u32(1024+0x5c,compat),u32(1024+0x60,incompat),u32(1024+0x64,ro),
            patch(1024+0x68,uuid),patch(1024+0x78,label)]
def fat(kind,label=b" NO NAME   ",serial=0xABCDEF12,ntfs=False):
    marker, off, serial_off, label_off = {
        "12":(b"FAT12   ",54,39,43),"16":(b"FAT16   ",54,39,43),
        "32":(b"FAT32   ",82,67,71),"msdos":(b"MSDOS",54,67,71),
    }[kind]
    result=[patch(off,marker),u32(serial_off,serial),patch(label_off,label),patch(510,b"\x55\xaa")]
    if ntfs: result.append(patch(3,b"NTFS"))
    return result
def btrfs(at=65536):
    return [patch(at+0x20,UUID),patch(at+0x40,b"_BHRfS_M")]
def iso(label=b"\0  ISO LABEL  ",dtype=1,version=1):
    return [patch(32768,bytes([dtype])+b"CD001"+bytes([version])),patch(32768+40,label)]
def swap(label=b" swap \x00",uuid=UUID,magic=b"SWAPSPACE2"):
    return [patch(PAGE-10,magic),patch(1036,uuid),patch(1052,label)]
def gpt(uuid=UUID):
    return [patch(512,b"EFI PART"),patch(512+56,uuid)]
def cases():
    return [
        ("empty",0,[]),("one_byte",1,[]),("short_squash",4,[patch(0,b"hsqs")]),("short_xfs",4,[patch(0,b"XFSB")]),
        ("xfs",512,xfs()),("xfs_zero_uuid",512,xfs(uuid=b"\0"*16)),("xfs_lossy_label",512,xfs(b"\xff\xe2\x82\x00")),
        ("xfs_leading_whitespace",512,xfs(b"\xc2\xa0hello \x00")),("xfs_trailing_unicode",512,xfs(b"ab\xe3\x80\x80\0")),
        ("xfs_only_magic",512,[patch(0,b"XFSB")]),("xfs_negative",512,[patch(0,b"XFSA")]),
        ("ext2",1536,ext()),("ext3",1536,ext(compat=4)),("ext4_extent",1536,ext(incompat=64)),
        ("ext4_64bit",1536,ext(incompat=128)),("ext4_huge",1536,ext(ro=8)),("ext4_dirnlink",1536,ext(ro=32)),
        ("ext4_priority",1536,ext(compat=4,incompat=64)),("ext_unknown_flags",1536,ext(compat=8,incompat=256,ro=1)),
        ("ext_short",1200,[patch(1080,b"\x53\xef")]),("ext_zero_uuid",1536,ext(uuid=b"\0"*16)),
        ("ext_lossy",1536,ext(label=b"  \xff  \x00")),("ext_trailing_unicode",1536,ext(label=b"  abc\xc2\xa0\x00")),
        ("fat12",512,fat("12",b" FAT12 LAB ")),("fat16_serial",512,fat("16",b"  LAB17    ",0x00010002)),
        ("fat32_zero_serial",512,fat("32",b"FAT32 LAB  ",0)),("fat_msdos",512,fat("msdos",b"MSDOS LAB  ")),
        ("fat_no_name",512,fat("16")),("fat_ntfs",512,fat("32",ntfs=True)),("fat_missing_marker",512,fat("16")[:-1]),
        ("fat_label_lossy",512,fat("16",b"\xffA\x00 B\0\0\0\0\0")),("fat_trim_unicode",512,fat("32",b"\xc2\xa0L\xe3\x80\x80\0\0")),
        ("btrfs",66048,btrfs()),("btrfs_short",65608,btrfs()),("btrfs_backup_only",131584,btrfs(131072)),
        ("iso",34816,iso()),("iso_bad_type",34816,iso(dtype=0)),("iso_bad_version",34816,iso(version=0)),
        ("iso_short",32775,[patch(32768,b"\x01CD001\x01")]),("iso_lossy",34816,iso(b"\xc2\xa0\xff\x00A\xe3\x80\x80\0")),
        ("swap",PAGE,swap()),("swap_zero_uuid",PAGE,swap(uuid=b"\0"*16)),("swap_old_magic",PAGE,swap(magic=b"SWAP-SPACE")),
        ("swap_short",PAGE-1,[patch(PAGE-10,b"SWAPSPACE")]),("swap_label_lossy",PAGE,swap(label=b"\xe2\x82\0")),
        ("dos_marker_only",512,[patch(510,b"\x55\xaa")]),("dos_short",511,[patch(510,b"\x55")]),
        ("gpt_bare_header",1024,gpt()),("gpt_nil_uuid",1024,gpt(b"\0"*16)),("gpt_short",600,gpt()[:1]),
        ("gpt_beats_dos",1024,[patch(510,b"\x55\xaa")]+gpt()),("swap_over_ext",max(PAGE,1536),ext()+swap()),
        ("ext_over_xfs",1536,xfs()+ext()),("xfs_over_fat",512,fat("16")+xfs()),("fat_over_btrfs",66048,btrfs()+fat("16")),
        ("iso_over_squash",34816,[patch(0,b"hsqs")]+iso()),("xfs_with_gpt",1024,xfs()+gpt()),
        ("swap_with_gpt",PAGE,swap()+gpt()),("ext_with_dos",1536,ext()+[patch(510,b"\x55\xaa")]),
    ]
def zig_quote(data):
    return '"' + ''.join(chr(b) if 32 <= b < 127 and b not in (34,92) else f'\\x{b:02x}' for b in data) + '"'

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("reference",type=Path);p.add_argument("fixture",type=Path);p.add_argument("receipt",type=Path)
    a=p.parse_args()
    with a.reference.open("rb") as f: assert hashlib.file_digest(f,"sha256").hexdigest()==PIN
    assert PAGE>=4096
    rows=[]
    with tempfile.TemporaryDirectory(prefix="bpoz106-blkid-oracle-") as dirname:
        work=Path(dirname);query=work/"query.xsh"
        query.write_text('let record = linux.blkid(fp"{args[0]}")?\nprint codec.encode("json", record)?\n')
        for name,size,patches in cases():
            image=work/"owned.img"
            fd=os.open(image,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
            with os.fdopen(fd,"wb") as f:
                f.truncate(size)
                for off,part in patches:
                    assert off+len(part)<=size,(name,off,len(part),size)
                    f.seek(off);f.write(part)
            before=image.lstat();assert stat.S_ISREG(before.st_mode) and before.st_nlink==1 and before.st_size==size
            original=image.read_bytes()
            result=subprocess.run([a.reference.resolve(),query,image],capture_output=True,timeout=10,check=False)
            assert result.returncode==0 and not result.stderr,(name,result)
            expected=json.loads(result.stdout)
            assert set(expected)=={"label","part_entry_uuid","part_table_type","type","uuid"}
            after=image.lstat();assert (after.st_ino,after.st_size)==(before.st_ino,before.st_size)
            assert image.read_bytes()==original, name
            rows.append({"name":name,"size":size,"patches":[{"offset":off,"hex":part.hex()} for off,part in patches],"expected":expected})
            image.unlink()
        query.write_text('match linux.blkid(fp"{args[0]}") {\n Ok(_) => print "unexpected ok"\n Err(failure) => { print codec.encode("json", {errno: failure.errno, message: failure.message, not_found: failure is NotFound})? }\n}\n')
        absent=subprocess.run([a.reference.resolve(),query,work/"not-present"],capture_output=True,timeout=10,check=False)
        assert absent.returncode==0 and not absent.stderr,absent
        failure=json.loads(absent.stdout)
        assert failure=={"errno":2,"message":"No such file or directory (os error 2)","not_found":True},failure
    a.receipt.write_text(json.dumps({"pin":PIN,"page":PAGE,"rows":rows,"private_missing_path":failure},indent=2)+"\n")
    lines=['//! Actual pinned b293 linux.blkid regular-file oracle.',
           'pub const Patch = struct { offset: u64, bytes: []const u8 };',
           'pub const Expected = struct { label: []const u8, part_entry_uuid: []const u8, part_table_type: []const u8, format: []const u8, uuid: []const u8 };',
           'pub const Case = struct { name: []const u8, size: u64, patches: []const Patch, expected: Expected };',
           f'pub const page = {PAGE};','pub const cases = [_]Case{']
    for row in rows:
        lines.append(f'    .{{ .name = "{row["name"]}", .size = {row["size"]}, .patches = &.{{')
        for v in row["patches"]:
            lines.append(f'        .{{ .offset = {v["offset"]}, .bytes = {zig_quote(bytes.fromhex(v["hex"]))} }},')
        lines.append("    }, .expected = .{")
        for k,v in row["expected"].items():
            lines.append(f'        .{"format" if k=="type" else k} = {zig_quote(v.encode())},')
        lines.append("    } },")
    lines.append("};")
    a.fixture.write_text("\n".join(lines)+"\n")
    print(len(rows),"actual pinned b293 regular-file rows")
if __name__=="__main__":
    main()
