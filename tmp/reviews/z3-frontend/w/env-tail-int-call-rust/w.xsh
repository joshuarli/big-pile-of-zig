proc f() -> Int {
  env ({PATH: "/a"}) {
  }
}
print ${f()}
