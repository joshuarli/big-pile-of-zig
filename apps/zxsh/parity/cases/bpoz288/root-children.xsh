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
let sub = root.open_root(p"sub")?
defer sub.close()
let directory = fp"{root.host_path()?}/sub"
defer { directory.chmod(0o700) }
directory.chmod(0o600)
let readable = sub.children(p".")?
assert readable.enumeration_succeeded
assert readable.children == [p"a", p"z"]
