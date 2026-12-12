let root = fs.tempdir()?
defer root.close()?
root.write(p"test", "data")?
root.symlink(target: p"test", path: p"link")?
print (root.stat(p"link")?.kind)
print (root.stat(p"link", follow_symlinks: true)?.size)
print (root.stat(p".")?.kind)
