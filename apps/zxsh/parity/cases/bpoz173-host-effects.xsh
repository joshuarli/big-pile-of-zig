proc opens() [fs, error] -> Int {
  unix.open_fd(p"a")?
}
proc checks() [error] -> Bool {
  p"a".is_file()?
}
print (opens())
print (checks())
