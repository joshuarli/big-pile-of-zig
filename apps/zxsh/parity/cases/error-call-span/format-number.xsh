proc f() -> Int {
  let r = 1.0.format_number("%f")
  let _ = r?
  return 1
}
print (f())
