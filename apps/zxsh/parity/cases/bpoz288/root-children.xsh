let root = fs.tempdir()?
defer root.close()?
root.mkdir(p"sub")?
root.write(p"sub/z", "last")?
root.write(p"sub/a", "first")?
let result = root.children(p"sub", max_entries: 1)?
print $result.state $result.enumeration_succeeded (result.children[0].display())
print (root.children(p".")?.state)
print (root.children(p"missing")?.state)
print (root.children(p".", max_entries: -1) is Err(_))
