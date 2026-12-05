proc f() -> Int {
  let r = p"/sys".strip_prefix(p"/not-sys")
  let _ = r?
  return 1
}
print (f())
