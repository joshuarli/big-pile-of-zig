let root = fs.tempdir()?
defer root.close()?
root.write(p"data", "text")?
root.chmod(p"data", 0o600)?
print (root.metadata(p"data")?.mode % 512)
print (root.chmod(p"data", -1) is Err(_))
