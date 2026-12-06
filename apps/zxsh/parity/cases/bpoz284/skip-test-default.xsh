test bare {
  test.skip()
}

test after_guard {
  guard false else { test.skip("guarded in the test"); return }
}
