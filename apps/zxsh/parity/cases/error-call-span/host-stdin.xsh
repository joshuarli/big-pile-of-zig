proc f() -> Int {
  let r = io.stdin_read(0)
  let _ = r?
  return 1
}
print (f())
