let root = fs.tempdir()?
root.mkdir(p"sub")
root.write(p"sub/new", "new")
root.write(p"kept", "kept")
var clobber = "clobbered"
match root.rename(from: p"sub/new", to: p"kept") {
  Ok(_) => clobber = "clobbered"
  Err(_) => clobber = "refused"
}
var kept = root.read_text(p"kept")?
root.rename(from: p"sub/new", to: p"kept", replace: true)
var replaced = root.read_text(p"kept")?
var moved = root.exists(p"sub/new")?
p"effects/observed.txt".write(f"{clobber}\n{kept}\n{replaced}\n{moved}\n")
print $clobber
print $kept
print $replaced
print $moved
