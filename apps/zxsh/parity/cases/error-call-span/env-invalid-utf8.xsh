proc f() -> Int {
  env ({NOPE_ZZ: b"\xff" as Path}) {
    let r = env.get("NOPE_ZZ")
    print (r?.trim())
  }
  return 1
}
print (f())
