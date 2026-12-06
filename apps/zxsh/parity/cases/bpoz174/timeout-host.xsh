let command = process.which("sh")?
print (command.basename())
let absolute = process.which(p"/bin/sh")?
print (absolute.display())
for name in ["", "xsh-missing-program-bpoz174", "."] {
  if let Err(failure) = process.which(name) { print (failure.message) }
}
match process.which("xsh-missing-program-bpoz174") {
  Ok(_) => print "unexpected executable"
  Err(is NotFound) => print "missing"
  Err(_) => print "wrong error"
}
let host = system.uname()?
print (host.sysname) (host.machine)
assert !host.release.is_empty()
assert !host.version.is_empty()
assert !host.nodename.is_empty()
