proc f() -> Unit {
  let result = try {
    fail "oops" when true
    3
  }
}
