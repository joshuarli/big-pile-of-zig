# Origin: archive.compress, archive.decompress and archive.decompress_bytes
# refusals in Rust XSH 2c92eebef (crates/xsh-codec/src/compression.rs,
# crates/xsh-archive/src/output.rs, crates/xsh-codec/src/budget.rs): format
# inference, level ranges per codec, open failures, the decoded-output budget
# and no-replace publication. An unhandled ArchiveError ends the script.
proc show(label: Str, outcome: Result[Unit, ArchiveError]) [io] {
  match outcome {
    Ok(_) => print f"{label}: ok"
    Err(failure) => print f"{label}: {failure.message}"
  }
}
proc show_bytes(label: Str, outcome: Result[Bytes, ArchiveError]) [io] {
  match outcome {
    Ok(data) => print f"{label}: ok {data.len()}"
    Err(failure) => print f"{label}: {failure.message}"
  }
}
fp"in.txt".write("alpha\n")
show("first", archive.compress(fp"in.txt", fp"out.gz"))
show("collision", archive.compress(fp"in.txt", fp"out.gz"))
show("replace", archive.compress(fp"in.txt", fp"out.gz", collision: .Replace))
show("decode collision", archive.decompress(fp"out.gz", fp"in.txt"))
show("unknown suffix", archive.compress(fp"in.txt", fp"out.zz"))
show("plain", archive.compress(fp"in.txt", fp"out.gz", format: .Plain))
show("gzip level", archive.compress(fp"in.txt", fp"o.gz", level: 10))
show("bzip2 level", archive.compress(fp"in.txt", fp"o.bz2", level: 0))
show("xz level", archive.compress(fp"in.txt", fp"o.xz", level: -1))
show("lzma level", archive.compress(fp"in.txt", fp"o.lzma", level: 10))
show("zstd level", archive.compress(fp"in.txt", fp"o.zst", level: -131073))
show("zstd high", archive.compress(fp"in.txt", fp"o.zst", level: 23))
show("no final name", archive.compress(fp"in.txt", fp"..", format: .Gzip))
show("missing source", archive.compress(fp"missing", fp"o2.gz"))
show("missing parent", archive.compress(fp"in.txt", fp"nowhere/o.gz"))
show("decode plain", archive.decompress(fp"out.gz", fp"plain.txt", format: .Plain))
show("decode unknown", archive.decompress(fp"in.txt", fp"unknown.txt"))
show("decode missing", archive.decompress(fp"missing.gz", fp"m.txt"))
show_bytes("bytes unknown", archive.decompress_bytes(fp"in.txt"))
show_bytes("bytes missing", archive.decompress_bytes(fp"missing.gz"))
show_bytes("bytes budget", archive.decompress_bytes(fp"out.gz", max_bytes: 3))
show_bytes("bytes exact", archive.decompress_bytes(fp"out.gz", max_bytes: 6))
fp"out.gz".remove()
fp"zeros.bin".write(bytes.zero(2097152)?)
archive.compress(fp"zeros.bin", fp"bomb.xz")?
show_bytes("bomb budget", archive.decompress_bytes(fp"bomb.xz", max_bytes: 1024))
show_bytes("bomb", archive.decompress_bytes(fp"bomb.xz"))
fp"bomb.xz".remove()
fp"zeros.bin".remove()
archive.compress(fp"in.txt", fp"in.txt", format: .Gzip)?
