let root = fs.tempdir()?
defer root.close()?
root.write(p"a", "new")?
root.write(p"b", "old")?
print (root.rename(from: p"a", to: p"b") is Err(_))
print (root.read_text(p"b")?)
root.rename(from: p"a", to: p"b", replace: true)?
print (root.read_text(p"b")?)
