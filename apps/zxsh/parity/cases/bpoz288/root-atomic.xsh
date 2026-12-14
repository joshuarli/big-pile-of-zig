let root = fs.tempdir()?
defer root.close()?
root.write_atomic(p"test", "old")?
root.write_atomic(p"test", b"new", mode: 0o640)?
print (root.read_text(p"test")?)
print (root.metadata(p"test")?.mode % 512)
