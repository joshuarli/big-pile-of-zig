pure check(value: Int) -> Result[Int] {
  assert value > 0
  value
}
let stored = check(-1)
let failed = stored is Err(_)
print $failed
