proc f() -> Int {
  env ({X: "1"}) {
    defer { print "x=${env.get("X")?}" }
    return 2
  }
  3
}
print ${f()}
