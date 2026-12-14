let root = fs.tempdir()?
defer root.close()?
root.write(p"test", "data")?
let read = root.read_regular(p"test", max_bytes: 4)?
print $read.kind $read.size (read.data == b"data")
print (root.read_regular(p"test", max_bytes: 3) is Err(_))
root.symlink(target: p"test", path: p"link")?
print (root.read_regular(p"link") is Err(_))
