proc plain(ok: Bool) -> Unit {
  let result = try {
    fail "oops" when ! ok
    3
  }
}
