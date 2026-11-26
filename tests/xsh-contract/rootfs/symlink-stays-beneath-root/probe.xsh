let root = fs.tempdir()?
root.symlink(target: p"/etc/hosts", path: p"escape")
var state = "escaped"
match root.read_text(p"escape") {
  Ok(_) => state = "escaped"
  Err(_) => state = "refused"
}
p"effects/observed.txt".write(f"{state}\n{root.readlink(p"escape")?}\n")
print $state
print (root.readlink(p"escape")?)
