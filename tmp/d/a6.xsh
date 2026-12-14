pure f(d: Int) {
  return Err(error.failure("stopped")) when d == 2
  d
}
print "${f(1)}"
