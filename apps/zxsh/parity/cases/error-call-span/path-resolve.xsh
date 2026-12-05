proc f() -> Int {
  let r = p"span-fixture-not-present".resolve()
  let _ = r?
  return 1
}
print (f())
