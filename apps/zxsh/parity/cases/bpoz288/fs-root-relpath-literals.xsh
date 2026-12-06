let root = fs.tempdir()?
print (root.read_bytes(p"../x")?)
root.mkdir(p"/abs")?
