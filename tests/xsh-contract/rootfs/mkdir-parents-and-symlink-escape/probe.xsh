let root = fs.tempdir()?
root.mkdir(p"x")
var duplicate = "accepted"
match root.mkdir(p"x") {
  Ok(_) => duplicate = "accepted"
  Err(_) => duplicate = "refused"
}
root.mkdir(p"x/y/z", parents: true)
root.mkdir(p"x/y/z", parents: true)
root.write(p"file", "data")
var onto_file = "accepted"
match root.mkdir(p"file", parents: true) {
  Ok(_) => onto_file = "accepted"
  Err(_) => onto_file = "refused"
}
root.symlink(target: p"/etc/hosts", path: p"escape")
var onto_link = "accepted"
match root.mkdir(p"escape", parents: true) {
  Ok(_) => onto_link = "accepted"
  Err(_) => onto_link = "refused"
}
var nested = root.exists(p"x/y/z")?
p"effects/observed.txt".write(f"{duplicate}\n{onto_file}\n{onto_link}\n{nested}\n")
print $duplicate
print $onto_file
print $onto_link
print $nested
