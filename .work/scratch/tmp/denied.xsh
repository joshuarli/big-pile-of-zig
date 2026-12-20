p"locked".mkdir()
p"locked/y".write("ok")
let locked = fs.open_root(p"locked")?
defer locked.close()
defer { p"locked".chmod(0o700) }
p"locked".chmod(0o600)
let listing = locked.children(p".")?
assert listing.enumeration_succeeded
assert listing.children == [p"y"]
