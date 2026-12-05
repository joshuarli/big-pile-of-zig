proc f() -> Int {
  let r = env.get("")
  let _ = r?
  return 1
}
print (f())
