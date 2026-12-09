# Origin: archive.create with a compressing writer in Rust XSH 2c92eebef
# (crates/xsh-archive/src/create.rs, tests/xsh/stdlib/archive.xsh): each
# codec by name and by the destination's suffix, round-tripped through
# archive.extract, and the level checks made before anything is opened. The
# compressed bytes are removed, since only their decoding is XSH's contract.
proc show(label: Str, outcome: Result[Unit, ArchiveError]) [io] {
  match outcome {
    Ok(_) => print f"{label}: ok"
    Err(failure) => print f"{label}: {failure.message}"
  }
}
proc made(label: Str, outcome: Result[Unit]) [io] {
  match outcome {
    Ok(_) => print f"{label}: ok"
    Err(failure) => print f"{label}: {failure.message}"
  }
}
p"src/dir".mkdir()
p"src/dir/a.txt".write("payload payload payload\n")
p"src/zeros".write(bytes.zero(256KiB)?)
made("gzip", archive.create(p"a.tar.gz", p"src", [p"."], .Tar, compression: .Gzip))
made("bzip2", archive.create(p"a.tbz2", p"src", [p"."], .Tar))
made("xz", archive.create(p"a.txz", p"src", [p"dir"], .Tar, level: 1))
made("lzma", archive.create(p"a.tar.lzma", p"src", [p"."], .Tar, compression: .Lzma))
made("zstd", archive.create(p"a.cpio", p"src", [p"."], .Cpio, compression: .Zstd, level: 3))
made("gzip level", archive.create(p"b.tar.gz", p"src", [p"."], .Tar, level: 10))
made("bzip2 level", archive.create(p"b.tar", p"src", [p"."], .Tar, compression: .Bzip2, level: 0))
made("plain level", archive.create(p"b.tar", p"src", [p"."], .Tar, level: 1))
made("missing root", archive.create(p"b.tar.gz", p"absent", [p"."], .Tar, level: 99))
for name in ["a.tar.gz", "a.tbz2", "a.txz", "a.tar.lzma"] {
  show(f"extract {name}", archive.extract(fp"{name}", fp"out-{name}", .Tar))
}
show("extract a.cpio", archive.extract(p"a.cpio", p"out-cpio", .Cpio))
print (p"out-a.tar.gz/dir/a.txt".read_text()?)
print (p"out-a.txz/dir/a.txt".read_text()?)
print (p"out-cpio/zeros".read_bytes()?.len())
for name in ["a.tar.gz", "a.tbz2", "a.txz", "a.tar.lzma", "a.cpio"] {
  fp"{name}".remove()
}
run sh -c "ls -a | sort"
