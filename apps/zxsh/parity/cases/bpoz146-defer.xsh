proc f() [io] {
  defer {
    assert true, "m"
  }
}
f()
