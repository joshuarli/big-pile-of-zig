p"src/dir/sub".mkdir()
p"src/dir/a.txt".write("alpha\n")
p"src/dir/sub/empty".write("")
p"src/exec.sh".write("#!/bin/sh\necho hi\n")
p"src/exec.sh".chmod(0o755)
p"src/dir/a.txt".chmod(0o640)
p"src/link".symlink(to: p"dir/a.txt")
p"src/messy".symlink(to: p"./missing//x/./y/")
p"src/dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd".mkdir()
p"src/dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd/ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff".write("long name\n")
p"src/far".symlink(to: p"tttttttttttttttttttttttttttttttttttttttttttttttttt/uuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuu")
fs.mkfifo(p"src/pipe", 0o644)?
archive.create(p"all.tar", p"src", [p"."], .Tar)?
archive.create(p"some.tar", p"src", [p"link", p"dir/sub", p"./exec.sh", p"dir//a.txt"], .Tar)?
archive.create(p"plain.tar.gz", p"src", [p"dir/a.txt"], .Tar, compression: .Plain)?
archive.create(p"all.tar", p"src", [p"exec.sh"], .Tar, collision: .Replace)?
archive.create(p"src/self.tar", p"src", [p"."], .Tar)?
run "tar" "-tvf" "all.tar"
run "tar" "-tf" "src/self.tar"
