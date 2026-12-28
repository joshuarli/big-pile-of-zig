#!/usr/bin/env python3
"""Actual pinned XSH partition writer oracle on new owned regular files only.

No block device, symlink, mount, loop, filesystem activation, or privilege.
The expected pure adapter output is independently validated against these
read-only receipts. Only the owned image fixture itself is written.
"""
import argparse
import hashlib
import json
import struct
import subprocess
import stat
import tempfile
from pathlib import Path
import zlib

PIN = "4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f"
DISK = "01234567-89ab-cdef-8012-3456789abcde"
PART = "11223344-5566-7788-99aa-bbccddeeff00"
LINUX = "0fc63daf-8483-4772-8e79-3d69d8477de4"
EFI = "c12a7328-f81f-11d2-ba4b-00a0c93ec93b"
OTHER = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"


def part(index=1,start=64,end=80,size=None,kind=LINUX,uuid=PART,name=""):
    return dict(index=index,start=start,end=end,size=end-start+1 if size is None else size,
                type=kind,uuid=uuid,name=name)


def table(label="gpt",id=DISK,sector=512,parts=()):
    return dict(label=label,id=id,sector_size=sector,partitions=list(parts))


def literal(value):
    if isinstance(value, dict):
        return "{" + ", ".join(f"{name}: {literal(item)}" for name,item in value.items()) + "}"
    if isinstance(value,list):
        return "[" + ", ".join(map(literal,value)) + "]"
    if isinstance(value,str):
        # XSH accepts the same JSON simple escapes except NUL, explicitly
        # written in its native hexadecimal string form.
        return json.dumps(value,ensure_ascii=False).replace("\\u0000","\\x00")
    return str(value)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def normalize_generated(image):
    """Only GUID entropy + affected validated checksums may vary."""
    b = bytearray(image)
    sector = 512
    crc_arrays = []
    guids = []
    for lba in (1,len(b)//sector-1):
        o=lba*sector
        assert b[o:o+8]==b"EFI PART"
        header=bytearray(b[o:o+92])
        checksum=struct.unpack_from("<I",header,16)[0]
        struct.pack_into("<I",header,16,0)
        assert zlib.crc32(header)==checksum
        entries_lba=struct.unpack_from("<Q",header,72)[0]
        count,stride,old_crc=struct.unpack_from("<III",header,80)
        assert count==128 and stride==128
        begin=entries_lba*sector
        arr=bytearray(b[begin:begin+count*stride])
        assert zlib.crc32(arr)==old_crc
        disk=bytes(header[56:72])
        uuid=bytes(arr[16:32])
        for guid in (disk,uuid):
            assert guid[7]>>4==4 and guid[8]>>6==2
        assert disk!=uuid
        guids.append((disk,uuid))
        # These correspond to deterministic raw provider bytes 0x10 and
        # 0x20 with reference version/variant masking and GPT wire order.
        normalized_disk = bytearray(b"\x10"*16)
        normalized_disk[7]=0x40
        normalized_disk[8]=0x90
        normalized_uuid = bytearray(b"\x20"*16)
        normalized_uuid[7]=0x40
        normalized_uuid[8]=0xa0
        header[56:72]=normalized_disk
        arr[16:32]=normalized_uuid
        new_crc=zlib.crc32(arr)
        struct.pack_into("<I",header,88,new_crc)
        struct.pack_into("<I",header,16,zlib.crc32(header))
        b[o:o+92]=header
        b[begin:begin+len(arr)]=arr
        crc_arrays.append(new_crc)
    assert guids[0]==guids[1] and crc_arrays[0]==crc_arrays[1]
    return bytes(b)


def emit_fixture(rows, path):
    def quote(value):
        return json.dumps(value,ensure_ascii=False).replace("\\u0000","\\x00")
    lines=["//! Generated from the exact published b293 owned regular-file partition oracle.",
           "pub fn Cases(comptime Table: type) type {",
           "    return struct {",
           "        pub const Case = struct { name: []const u8, size: usize, fill: u8, previous_gpt: bool, table: Table, status: []const u8, input_sha256: []const u8, output_sha256: []const u8 };",
           "        pub const rows = [_]Case{"]
    for r in rows:
        t=r["table"]
        previous=r["name"] in ("invalid-dos-after-gpt","valid-dos-after-gpt")
        fill=0x73 if r["name"]=="generated-disk-and-part-uuid" else 0xa5
        lines.append("            .{ .name = "+quote(r["name"])+", .size = "+str(r["size"])+
                     ", .fill = "+str(fill)+", .previous_gpt = "+str(previous).lower()+
                     ", .table = .{ .label = "+quote(t["label"])+", .id = "+quote(t["id"])+
                     ", .sector_size = "+str(t["sector_size"])+", .partitions = &.{")
        for part in t["partitions"]:
            fields=[]
            for name,value in part.items():
                name="kind" if name=="type" else name
                fields.append("."+name+" = "+(quote(value) if isinstance(value,str) else str(value)))
            lines.append("                .{ "+", ".join(fields)+" },")
        lines.append("            } }, .status = "+quote(r["status"])+
                     ", .input_sha256 = "+quote(r["input_sha256"])+
                     ", .output_sha256 = "+quote(r["output_sha256"])+" },")
    lines += ["        };","    };","}"]
    path.write_text("\n".join(lines)+"\n")


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference",type=Path)
    parser.add_argument("receipt",type=Path)
    parser.add_argument("--fixture", type=Path)
    args=parser.parse_args()
    with args.reference.open("rb") as binary:
        assert hashlib.file_digest(binary,"sha256").hexdigest()==PIN
    rows=[]
    with tempfile.TemporaryDirectory(prefix="bpoz106-writer-owned-") as temp:
        root=Path(temp)
        script=root/"query.xsh"
        serial=0
        def invoke(name,description,expected,size=131072,fill=0xa5,initial=None,generated=False):
            nonlocal serial
            path=root/f"owned-{serial}.img"
            serial+=1
            original=bytes([fill])*size if initial is None else initial
            assert len(original)==size
            with path.open("xb") as file:
                file.write(original)
            before=path.lstat()
            assert stat.S_ISREG(before.st_mode) and before.st_nlink==1
            script.write_text('match linux.write_partition_table(fp"{args[0]}", '+literal(description)+''') {
  Ok(_) => { print "ok" }
  Err(failure) => { print $failure.message }
}
''')
            result=subprocess.run([str(args.reference.resolve()),str(script),str(path)],
                                  text=True,capture_output=True,timeout=15,check=False)
            assert result.returncode==0 and not result.stderr,(name,result)
            actual=result.stdout.strip()
            assert actual==expected,(name,expected,actual)
            after=path.lstat()
            assert stat.S_ISREG(after.st_mode) and after.st_ino==before.st_ino and after.st_size==size
            contents=path.read_bytes()
            if expected!="ok":
                assert contents==original,name
            normalized=normalize_generated(contents) if generated else contents
            rows.append(dict(name=name,table=description,size=size,status=actual,
                             input_sha256=sha(original),output_sha256=sha(normalized),
                             entropy_normalized=generated,unchanged=contents==original))
            return contents

        sample=table(parts=[part(128,200,210,kind=EFI,uuid=OTHER,name="x"*36),
                            part(3,64,127,kind=LINUX,uuid=PART,name="root🚀")])
        gpt=invoke("fixed-gpt",sample,"ok")
        assert sha(gpt)=="0f7a2959bf975bd2e17cfd1e317a2a9ce0afeb615ce173ead0ea2fab152fc865"
        dos=table("dos","0x87654321",parts=[part(4,64,127,kind="83",uuid="")])
        invoke("invalid-dos-after-gpt",dict(dos,id="invalid"),"invalid DOS disk identifier",initial=gpt)
        replaced=invoke("valid-dos-after-gpt",dos,"ok",initial=gpt)
        assert sha(replaced)=="d07c801663604731f0b648336a8cd8c71c05932117e74411a6e02cf31104d5f9"
        generated=table(id="",parts=[part(uuid="",name="generated🚀")])
        invoke("generated-disk-and-part-uuid",generated,"ok",fill=0x73,generated=True)

        invalid = [
            ("geometry-before-label",table("wrong","",1024),"table sector size does not match device geometry",131072),
            ("label",table("wrong",""),"partition-table label must be `dos` or `gpt`",131072),
            ("small-dos",table("dos",""),"device is too small for DOS",512),
            ("small-gpt",table("gpt",DISK),"device is too small for GPT",33*512),
            ("dos-index",table("dos","",parts=[part(5,kind="83",uuid="")]),"partition index is invalid or duplicated",131072),
            ("duplicate-index-before-extent",table(parts=[part(),part(1,90,95,size=0,uuid=OTHER)]),"partition index is invalid or duplicated",131072),
            ("extent",table(parts=[part(size=0)]),"partition extent is invalid or outside the usable LBA range",131072),
            ("overlap",table(parts=[part(),part(2,70,90,uuid=OTHER)]),"partition extents overlap",131072),
            ("later-index-before-earlier-overlap",table(parts=[part(),part(2,70,90,uuid=OTHER),part(129,100,110)]),"partition index is invalid or duplicated",131072),
            ("dos-type",table("dos","",parts=[part(kind="zz",uuid="")]),"invalid DOS partition type",131072),
            ("dos-extended-type",table("dos","",parts=[part(kind="05",uuid="")]),"empty and extended DOS partition types are unsupported",131072),
            ("dos-uuid",table("dos","",parts=[part(kind="83")]),"DOS partitions cannot store UUIDs or names",131072),
            ("gpt-disk-id",table(id="invalid",parts=[part()]),"invalid GPT id GUID",131072),
            ("gpt-type-id",table(parts=[part(kind="invalid")]),"invalid GPT type GUID",131072),
            ("gpt-zero-type",table(parts=[part(kind="00000000-0000-0000-0000-000000000000")]),"invalid GPT type GUID",131072),
            ("gpt-part-id",table(parts=[part(uuid="invalid")]),"invalid GPT uuid GUID",131072),
            ("gpt-duplicate-id",table(parts=[part(uuid=DISK)]),"GPT UUIDs must be distinct",131072),
            ("gpt-long-name",table(parts=[part(name="x"*37)]),"GPT name exceeds 36 UTF-16 units or contains NUL",131072),
            ("gpt-nul-name",table(parts=[part(name="bad\x00name")]),"GPT name exceeds 36 UTF-16 units or contains NUL",131072),
        ]
        for name,description,message,size in invalid:
            invoke(name,description,message,size=size)

    args.receipt.write_text(json.dumps({"schema":1,"pin":PIN,"rows":rows},indent=2)+"\n")
    if args.fixture:
        emit_fixture(rows,args.fixture)
    print(f"{len(rows)}/{len(rows)} actual owned regular-file partition byte/diagnostic rows")


if __name__=="__main__":
    main()
