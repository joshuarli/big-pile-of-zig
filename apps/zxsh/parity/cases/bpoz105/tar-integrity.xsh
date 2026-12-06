# Origin: validation before publication in Rust XSH 2c92eebef
# (crates/xsh-archive/src/extract.rs and tar_reader.rs,
# tests/xsh/stdlib/archive.xsh): a missing trailer, data after the trailer, a
# body cut short and a damaged header publish nothing, leave no stage behind
# and leave an existing destination as it was.
proc show(label: Str, outcome: Result[Unit, ArchiveError]) [io] {
  match outcome {
    Ok(_) => print f"{label}: ok"
    Err(failure) => print f"{label}: {failure.message}"
  }
}
p"src".mkdir()
p"src/a.txt".write("payload payload payload\n")
p"src/b.txt".write("second\n")
archive.create(p"pkg.tar", p"src", [p"a.txt", p"b.txt"], .Tar)?
let plain = p"pkg.tar".read_bytes()?
p"no-trailer.tar".write(plain[..1024])
show("no trailer", archive.extract(p"no-trailer.tar", p"out-no-trailer", .Tar))
p"garbage.tar".write(bytes.concat([plain, b"appended payload that no reader would show"]))
show("garbage", archive.extract(p"garbage.tar", p"out-garbage", .Tar))
p"cut-body.tar".write(plain[..530])
show("cut body", archive.extract(p"cut-body.tar", p"out-cut-body", .Tar))
p"header.tar".write(bytes.concat([plain[..20], b"X", plain[21..]]))
show("header", archive.extract(p"header.tar", p"out-header", .Tar))
p"keep".mkdir()
p"keep/b.txt".mkdir()
p"keep/b.txt/marker".write("untouched")
show("conflict", archive.extract(p"pkg.tar", p"keep", .Tar))
show("missing parents", archive.extract(p"garbage.tar", p"x/y/z", .Tar))
run sh -c "find . -name '.xsh-archive-*' -print; ls -a | sort; ls -a keep | sort"
print (p"keep/b.txt/marker".read_text()?)
archive.extract(p"garbage.tar", p"final", .Tar)?
