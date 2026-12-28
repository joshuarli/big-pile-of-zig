# BPOZ-106: pure partition writer golden vectors

The exact Rust XSH source `src/modules/linux/block.rs` has blob
f1e466972fc0878076cf1f29f200486c6c8c74f6 at both package reference
88c37ad65c5261e6b0ca11ace62347496119a425 and current ZXSH reference
6aa5a740. Its actual DOS and GPT writer implementations are identical.
They validate all extents before publication, preserve DOS boot/padding
bytes, encode type/UUID and UTF-16 GPT names, emit both checksummed GPT
headers and arrays, and retire recognized GPT headers on DOS replacement.

The Zig fixture encoder is not real device I/O. It receives the caller's
UUID entropy (the Rust writer reads urandom for empty IDs) and applies the
version/variant bits deterministically. No disk is opened, no kernel call
or filesystem mutation occurs. The full-device runtime/privileged gate is
separate. The sparse metadata plan is bounded independently of disk size.

Independent golden calculation executed in Python 3.12.16's standard
library using struct packing, uuid mixed-endian layout, zlib CRC32 and
hashlib full-fixture SHA256 (not an implementation dependency). Its
observed expectations are:

```text
gpt512 131072 0f7a2959bf975bd2e17cfd1e317a2a9ce0afeb615ce173ead0ea2fab152fc865
gpt4096-generated 262144 c0903d40c58aaddbca8da7d5b0fda1b143f2e67e49d963e9f83c18bf5a8550e5
dos4096 262144 2db2f8d9b6b6836eecb4ab8b83f9508ed5f657184b8b8df1bacf42797ec996d4
gpt-to-dos 131072 d07c801663604731f0b648336a8cd8c71c05932117e74411a6e02cf31104d5f9
entry_crc512 0x45973fbc primary_header_crc512 0x74f9f065 backup_header_crc512 0x5c07fbb9
entry_crc4096 0x3c1c0a6a primary_header_crc4096 0x436085e2 backup_header_crc4096 0xb1e79f58
```

Reproduce the four golden images without opening any file:

```python
import struct, uuid, zlib, hashlib

def gpt(bg, sector, count, disk, parts):
    image = bytearray([bg]) * (sector * count)
    prefix = bytearray(sector)
    prefix[446:462] = bytes([0, 0, 2, 0, 238, 255, 255, 255]) + struct.pack(
        "<II", 1, min(count - 1, 2**32 - 1))
    prefix[510:512] = b"\x55\xaa"
    image[:sector] = prefix
    entries = bytearray(16384)
    es = (len(entries) + sector - 1) // sector
    first, last = 2 + es, count - es - 2
    for idx, start, end, kind, uid, name in parts:
        p = (idx - 1) * 128
        entries[p:p+16] = uuid.UUID(kind).bytes_le
        entries[p+16:p+32] = uuid.UUID(uid).bytes_le
        struct.pack_into("<QQQ", entries, p+32, start, end, 0)
        raw = name.encode("utf-16-le")
        entries[p+56:p+56+len(raw)] = raw
    crc = zlib.crc32(entries)
    def header(cur, alt, table):
        h = bytearray(sector)
        struct.pack_into("<8sIIIIQQQQ16sQIII", h, 0, b"EFI PART", 0x10000,
            92, 0, 0, cur, alt, first, last, uuid.UUID(disk).bytes_le,
            table, 128, 128, crc)
        struct.pack_into("<I", h, 16, zlib.crc32(h[:92]))
        return h
    padded = entries + bytes(es * sector - len(entries))
    backup = count - es - 1
    image[sector:2*sector] = header(1, count-1, 2)
    image[2*sector:(2+es)*sector] = padded
    image[backup*sector:(backup+es)*sector] = padded
    image[(count-1)*sector:] = header(count-1, 1, backup)
    return image, crc

def dos(image, sector, ident, parts):
    out = bytearray(image)
    old, count = out[:512], len(image)//sector
    if old[510:512] == b"\x55\xaa" and any(old[450+i*16] == 0xee for i in range(4)) and count > 2:
        for lba in (1,count-1):
            if out[lba*sector:lba*sector+8] == b"EFI PART":
                out[lba*sector:(lba+1)*sector] = bytes(sector)
    out[446:510] = bytes(64)
    if ident is not None:
        struct.pack_into("<I", out, 440, ident)
    for idx, start, size, kind in parts:
        p = 446 + (idx-1)*16
        out[p:p+16] = bytes([0,255,255,255,kind,255,255,255]) + struct.pack("<II",start,size)
    out[510:512] = b"\x55\xaa"
    return out

linux = "0fc63daf-8483-4772-8e79-3d69d8477de4"
efi = "c12a7328-f81f-11d2-ba4b-00a0c93ec93b"
a, crc = gpt(0xa5, 512, 256, "01234567-89ab-cdef-8012-3456789abcde", [
    (128,200,210,efi,"aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee","x"*36),
    (3,64,127,linux,"11223344-5566-7788-99aa-bbccddeeff00","root🚀")])
b, c2 = gpt(0x73,4096,64,"10101010-1010-4010-9010-101010101010", [
    (1,6,58,linux,"20202020-2020-4020-a020-202020202020","λ𐐷")])
d = dos(bytearray([0xa5])*4096*64,4096,0x12345678,[(4,63,1,0xef),(1,1,1,0x83)])
e = dos(a,512,0x87654321,[(4,64,64,0x83)])
for n,i in [("gpt512",a),("gpt4096-generated",b),("dos4096",d),("gpt-to-dos",e)]:
    print(n,len(i),hashlib.sha256(i).hexdigest())
print("entry_crc512",hex(crc),"primary_header_crc512",
    hex(struct.unpack_from("<I",a,512+16)[0]),"backup_header_crc512",
    hex(struct.unpack_from("<I",a,len(a)-512+16)[0]))
print("entry_crc4096",hex(c2),"primary_header_crc4096",
    hex(struct.unpack_from("<I",b,4096+16)[0]),"backup_header_crc4096",
    hex(struct.unpack_from("<I",b,len(b)-4096+16)[0]))
```

Focused actual Linux x86_64 Zig 0.17.1 ReleaseSafe tests: 6/6 passed on
the formatted source blob 4206e7eeaab0354e9f3d451611d730236f8d2454
(SHA256 14bd1e5a21cb0756513966a9194e0f482e7f5ec47b342d4bef3602e099ff64cb),
fmt exit 0. Actual pinned Rust XSH 6aa5a740 executed GPT512, invalid DOS
replacement and valid DOS replacement on a newly created ordinary 131072-byte
scratch file (not a device). The three observed full-fixture SHA256 values
match the independent goldens respectively; the invalid replacement left all
bytes unchanged. Rust regular-file geometry is 512, so 4096-sector goldens
remain independent in-memory controls only. Package/ARM64/macOS qualification
and real device runtime remain separate. No privileged-device or production
qualification follows.
