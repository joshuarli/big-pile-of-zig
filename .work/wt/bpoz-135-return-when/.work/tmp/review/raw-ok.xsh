proc choose(value, flag: Bool) {
  return Ok(value) when flag
  value
}
print ${choose(3, true)?} ${choose(4, false)?}
