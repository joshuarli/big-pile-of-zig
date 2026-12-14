proc f(d: Int) -> Unit {
  return Err(error.failure("stopped")) when d == 2
}
f(1)
