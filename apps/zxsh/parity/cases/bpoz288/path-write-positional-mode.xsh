let root = fs.tempdir()?.host_path()?
let positional = fp"{root}/p"
positional.write(b"one", 0o604)
print (fs.stat(positional)?.mode % 0o1000)
positional.write("two", 0o640)
print (fs.stat(positional)?.mode % 0o1000) (positional.read_text()?)
let q = fp"{root}/q"
q.write("x", 0o640)
print (fs.stat(q)?.mode % 0o1000)
