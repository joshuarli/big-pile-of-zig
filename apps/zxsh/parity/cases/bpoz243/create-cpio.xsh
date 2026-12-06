p"src/dir/sub".mkdir()
p"src/dir/a.txt".write("alpha\n")
p"src/dir/sub/empty".write("")
p"src/exec.sh".write("#!/bin/sh\necho hi\n")
p"src/exec.sh".chmod(0o755)
p"src/link".symlink(to: p"dir/a.txt")
fs.mkfifo(p"src/pipe", 0o600)?
run "touch" "-h" "-t" "200102030405.06" "src/dir/a.txt" "src/dir/sub/empty" "src/exec.sh" "src/link" "src/pipe" "src/dir/sub" "src/dir"
archive.create(p"all.cpio", p"src", [p"."], .Cpio)?
archive.create(p"some.cpio", p"src", [p"link", p"dir/sub"], .Cpio)?
run "tar" "-tvf" "all.cpio"
