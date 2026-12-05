p"stat-dir".mkdir()?
p"stat-dir/file".write("hello\n")?
let file = fs.stat(p"stat-dir/file")?
print ${file.kind} ${file.size} ${file.nlink}
let dir = fs.stat(p"stat-dir")?
print ${dir.kind}
print ${fs.stat(p"stat-dir", follow_symlinks: true)?.ino == dir.ino}
print ${fs.stat(p"stat-dir/file", follow_symlinks: false)?.dev == dir.dev}
match fs.stat(p"stat-dir/missing") {
  Ok(_) => print "ok"
  Err(error) => print $error.message
}
cd (p"stat-dir") { print ${fs.stat(p"file")?.size} }
let stored = fs.stat(p"stat-dir/missing")
let _ = stored?
