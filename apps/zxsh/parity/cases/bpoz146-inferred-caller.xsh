proc inner() {
  assert true
}
proc outer() [io] {
  inner()
}
outer()
