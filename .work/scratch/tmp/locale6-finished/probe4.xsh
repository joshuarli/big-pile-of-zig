proc f(ok: Bool) {
  let result = try {
    fail "oops" when ! ok
    3
  }
  assert result? == 3
}
f(true)?
