proc parse_uint(s: Str, min: Int) [error] -> Int {
  let value = s.parse_int()?
  if value < min { return min }
  return value
}
assert parse_uint("42", 10) == 42
