proc f() -> Int {
  let r = unix.open_fd(p"span-fixture-not-present")
  let _ = r?
  return 1
}
print (f())
