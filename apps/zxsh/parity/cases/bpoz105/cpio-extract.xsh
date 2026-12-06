# Origin: archive.extract of newc CPIO archives in Rust XSH 2c92eebef
# (crates/xsh-archive/src/cpio_reader.rs and extract.rs): an archive made by
# archive.create, one made by bsdcpio with a hard-link set, and a truncated one.
proc show(label: Str, outcome: Result[Unit, ArchiveError]) [io] {
  match outcome {
    Ok(_) => print f"{label}: ok"
    Err(failure) => print f"{label}: {failure.message}"
  }
}
p"src/dir".mkdir()
p"src/dir/a.txt".write("alpha\n")
p"src/link".symlink(to: p"dir/a.txt")
archive.create(p"pkg.cpio", p"src", [p"."], .Cpio)?
show("cpio", archive.extract(p"pkg.cpio", p"out", .Cpio))
print (p"out/dir/a.txt".read_text()?)
print (p"out/link".readlink()?.display())
show("cpio bytes", archive.extract(p"pkg.cpio".read_bytes()?, p"bytes", .Cpio))
p"hl".mkdir()
p"hl/one".write("shared\n")
run sh -c "cd hl && ln one two && printf 'one\ntwo\n' | cpio -o --format newc > ../links.cpio 2>/dev/null"
show("link set", archive.extract(p"links.cpio", p"links", .Cpio))
p"links.cpio".remove()
let whole = p"pkg.cpio".read_bytes()?
p"cut.cpio".write(whole[..200])
show("cut", archive.extract(p"cut.cpio", p"cut", .Cpio))
run sh -c "ls -a | sort"
