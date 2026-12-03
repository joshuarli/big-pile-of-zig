pure make(value: Int) -> Result[Int] { Ok(value) }
proc choose(value, flag: Bool) {
  return make(3) when flag
  4
}
print ${choose(1, true)?} ${choose(1, false)?}
