proc f() -> Int {
  let r = json.decode("{")
  let _ = r?
  return 1
}
print (f())
