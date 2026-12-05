proc f() -> Int {
  let r = env.get("NOPE_ZZ")
  print (r?.trim())
  return 1
}
print (f())
