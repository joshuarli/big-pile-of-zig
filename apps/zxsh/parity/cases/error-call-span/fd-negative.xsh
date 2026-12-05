proc f() -> Int {
  let r = unix.read_fd(-1, 1)
  let _ = r?
  return 1
}
print (f())
