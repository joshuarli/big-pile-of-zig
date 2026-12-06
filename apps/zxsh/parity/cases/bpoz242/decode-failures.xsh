# Origin: decoder failures of archive.decompress_bytes in Rust XSH 2c92eebef
# (crates/xsh-codec/src/compression.rs and src/modules/archive/mod.rs): each
# codec's truncated, damaged, mislabeled, empty and trailing-garbage input
# reports its kind and the message XSH's decoders give.
proc show(label: Str, outcome: Result[Bytes, ArchiveError]) [io] {
  match outcome {
    Ok(data) => print f"{label}: ok {data.len()}"
    Err(failure) => print f"{label}: {failure.message}"
  }
}
fp"in.txt".write("alpha beta gamma delta\n")

archive.compress(fp"in.txt", fp"a.gz")?
let packed_gz = fp"a.gz".read_bytes()?
fp"t.gz".write(packed_gz[..packed_gz.len() - 3])
show("truncated gz", archive.decompress_bytes(fp"t.gz"))
fp"c.gz".write(bytes.concat([packed_gz[..packed_gz.len() - 6], b"\x00\x00\x00\x00\x00\x00"]))
show("damaged gz", archive.decompress_bytes(fp"c.gz"))
fp"h.gz".write(packed_gz[..8])
show("header gz", archive.decompress_bytes(fp"h.gz", format: .Gzip))
fp"g.gz".write(bytes.concat([packed_gz, b"garbage"]))
show("trailing gz", archive.decompress_bytes(fp"g.gz"))
fp"e.gz".write(b"")
show("empty gz", archive.decompress_bytes(fp"e.gz", format: .Gzip))
show("plain as gz", archive.decompress_bytes(fp"in.txt", format: .Gzip))
for name in ["a", "t", "c", "h", "g", "e"] {
  fp"{name}.gz".remove()
}

archive.compress(fp"in.txt", fp"a.bz2")?
let packed_bz2 = fp"a.bz2".read_bytes()?
fp"t.bz2".write(packed_bz2[..packed_bz2.len() - 3])
show("truncated bz2", archive.decompress_bytes(fp"t.bz2"))
fp"c.bz2".write(bytes.concat([packed_bz2[..packed_bz2.len() - 6], b"\x00\x00\x00\x00\x00\x00"]))
show("damaged bz2", archive.decompress_bytes(fp"c.bz2"))
fp"h.bz2".write(packed_bz2[..8])
show("header bz2", archive.decompress_bytes(fp"h.bz2", format: .Bzip2))
fp"g.bz2".write(bytes.concat([packed_bz2, b"garbage"]))
show("trailing bz2", archive.decompress_bytes(fp"g.bz2"))
fp"e.bz2".write(b"")
show("empty bz2", archive.decompress_bytes(fp"e.bz2", format: .Bzip2))
show("plain as bz2", archive.decompress_bytes(fp"in.txt", format: .Bzip2))
for name in ["a", "t", "c", "h", "g", "e"] {
  fp"{name}.bz2".remove()
}

archive.compress(fp"in.txt", fp"a.xz")?
let packed_xz = fp"a.xz".read_bytes()?
fp"t.xz".write(packed_xz[..packed_xz.len() - 3])
show("truncated xz", archive.decompress_bytes(fp"t.xz"))
fp"c.xz".write(bytes.concat([packed_xz[..packed_xz.len() - 6], b"\x00\x00\x00\x00\x00\x00"]))
show("damaged xz", archive.decompress_bytes(fp"c.xz"))
fp"h.xz".write(packed_xz[..8])
show("header xz", archive.decompress_bytes(fp"h.xz", format: .Xz))
fp"g.xz".write(bytes.concat([packed_xz, b"garbage"]))
show("trailing xz", archive.decompress_bytes(fp"g.xz"))
fp"e.xz".write(b"")
show("empty xz", archive.decompress_bytes(fp"e.xz", format: .Xz))
show("plain as xz", archive.decompress_bytes(fp"in.txt", format: .Xz))
for name in ["a", "t", "c", "h", "g", "e"] {
  fp"{name}.xz".remove()
}

archive.compress(fp"in.txt", fp"a.lzma")?
let packed_lzma = fp"a.lzma".read_bytes()?
fp"c.lzma".write(bytes.concat([packed_lzma[..packed_lzma.len() - 6], b"\x00\x00\x00\x00\x00\x00"]))
show("damaged lzma", archive.decompress_bytes(fp"c.lzma"))
fp"h.lzma".write(packed_lzma[..8])
show("header lzma", archive.decompress_bytes(fp"h.lzma", format: .Lzma))
fp"g.lzma".write(bytes.concat([packed_lzma, b"garbage"]))
show("trailing lzma", archive.decompress_bytes(fp"g.lzma"))
fp"e.lzma".write(b"")
show("empty lzma", archive.decompress_bytes(fp"e.lzma", format: .Lzma))
show("plain as lzma", archive.decompress_bytes(fp"in.txt", format: .Lzma))
for name in ["a", "c", "h", "g", "e"] {
  fp"{name}.lzma".remove()
}

archive.compress(fp"in.txt", fp"a.zst")?
let packed_zst = fp"a.zst".read_bytes()?
fp"t.zst".write(packed_zst[..packed_zst.len() - 3])
show("truncated zst", archive.decompress_bytes(fp"t.zst"))
fp"c.zst".write(bytes.concat([packed_zst[..packed_zst.len() - 6], b"\x00\x00\x00\x00\x00\x00"]))
show("damaged zst", archive.decompress_bytes(fp"c.zst"))
fp"h.zst".write(packed_zst[..8])
show("header zst", archive.decompress_bytes(fp"h.zst", format: .Zstd))
fp"g.zst".write(bytes.concat([packed_zst, b"garbage"]))
show("trailing zst", archive.decompress_bytes(fp"g.zst"))
fp"e.zst".write(b"")
show("empty zst", archive.decompress_bytes(fp"e.zst", format: .Zstd))
show("plain as zst", archive.decompress_bytes(fp"in.txt", format: .Zstd))
for name in ["a", "t", "c", "h", "g", "e"] {
  fp"{name}.zst".remove()
}
