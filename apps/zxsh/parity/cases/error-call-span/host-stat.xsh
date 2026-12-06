proc f() -> Int {
  let r = fs.stat(p"span-fixture-not-present")
  let _ = r?
  return 1
}
print (f())
