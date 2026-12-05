proc f() -> Int {
  let r = env.get_or("", "fallback")
  let _ = r?
  return 1
}
print (f())
