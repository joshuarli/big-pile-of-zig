proc f() -> Int {
  let r = bytes.read_at(p"span-fixture-not-present", 0, 1)
  let _ = r?
  return 1
}
print (f())
