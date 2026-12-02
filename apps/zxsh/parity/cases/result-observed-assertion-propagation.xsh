pure check(value: Int) -> Result[Int] {
  assert value > 0
  value
}
let stored = check(-1)
let value = stored?
print $value
