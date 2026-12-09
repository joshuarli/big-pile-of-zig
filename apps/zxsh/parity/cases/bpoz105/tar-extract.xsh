# Origin: archive.extract of a TAR archive in Rust XSH 2c92eebef
# (crates/xsh-archive/src/extract.rs, tests/xsh/stdlib/archive.xsh): fresh and
# existing destinations, member filters, stripped components, collision and
# replacement, symbolic links and the modes extraction applies.
proc show(label: Str, outcome: Result[Unit, ArchiveError]) [io] {
  match outcome {
    Ok(_) => print f"{label}: ok"
    Err(failure) => print f"{label}: {failure.message}"
  }
}
p"src/dir/sub".mkdir()
p"src/dir/a.txt".write(" alpha\n", mode: 0o640)
p"src/dir/other.txt".write(" other\n")
p"src/dir/sub/deep.txt".write("deep\n")
p"src/exec.sh".write("#!/bin/sh\n")
p"src/exec.sh".chmod(0o755)
p"src/link".symlink(to: p"dir/a.txt")
archive.create(p"pkg.tar", p"src", [p"."], .Tar)?
show("fresh", archive.extract(p"pkg.tar", p"out", .Tar))
print (p"out/dir/a.txt".read_text()?)
print f"{p"out/dir/a.txt".metadata()?.mode % 512} {p"out/exec.sh".metadata()?.mode % 512}"
print (p"out/link".readlink()?.display())
show("collision", archive.extract(p"pkg.tar", p"out", .Tar))
p"out/dir/a.txt".write("stale")
show("replace member", archive.extract(p"pkg.tar", p"out", .Tar, collision: .Replace, members: [p"dir/a.txt"]))
print (p"out/dir/a.txt".read_text()?)
show("replace all", archive.extract(p"pkg.tar", p"out", .Tar, collision: .Replace))
show("selected", archive.extract(p"pkg.tar", p"selected", .Tar, members: [p"dir/sub", p"./exec.sh"]))
show("stripped", archive.extract(p"pkg.tar", p"stripped", .Tar, strip_components: 1))
show("stripped away", archive.extract(p"pkg.tar", p"empty", .Tar, strip_components: 3))
show("nested parents", archive.extract(p"pkg.tar", p"a/b/c", .Tar, members: [p"link"]))
p"merge/dir".mkdir()
p"merge/keep.txt".write("keep\n")
show("merge", archive.extract(p"pkg.tar", p"merge", .Tar))
show("bad filter", archive.extract(p"pkg.tar", p"filtered", .Tar, members: [p"../x"]))
p"file-dest".write("x")
show("file destination", archive.extract(p"pkg.tar", p"file-dest", .Tar))
run sh -c "find out selected stripped empty a merge -print | sort"
