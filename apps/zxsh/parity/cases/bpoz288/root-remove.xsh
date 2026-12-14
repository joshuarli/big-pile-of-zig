let root = fs.tempdir()?
defer root.close()?
root.mkdir(p"sub")?
root.write(p"sub/target", "text")?
root.symlink(target: p"target", path: p"sub/link")?
root.remove(p"sub/link")?
print (root.exists(p"sub/target")?)
print (root.remove(p"sub", dir: true) is Err(_))
root.remove(p"sub/target")?
root.remove(p"sub", dir: true)?
print (root.exists(p"sub")?)
