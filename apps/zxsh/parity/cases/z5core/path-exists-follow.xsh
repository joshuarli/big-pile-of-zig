let root = fs.open_root(p".")?
root.symlink(target: p"missing", path: p"dangle".require(RelPath)?)
root.symlink(target: p"loop", path: p"loop".require(RelPath)?)
root.mkdir(p"dir".require(RelPath)?)
root.symlink(target: p"dir", path: p"dirlink".require(RelPath)?)
for name in ["dangle", "loop", "dir", "dirlink", "absent"] {
  let path = name as Path
  let followed = path.exists()?
  let entry = path.exists(follow_symlinks: false)?
  let explicit = path.exists(follow_symlinks: true)?
  print "${name} ${followed} ${entry} ${explicit}"
}
let follow = false
if p"dangle".exists(follow_symlinks: follow) { print "dangling entry" }
if p"dangle".exists() { print "dangling target" }
root.mkdir(p"locked".require(RelPath)?)
run chmod 0 locked
let locked = p"locked/inside".exists(follow_symlinks: false)
match locked { Ok(v) => print (v); Err(_) => print "locked failed" }
