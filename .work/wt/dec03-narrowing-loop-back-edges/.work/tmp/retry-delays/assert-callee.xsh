proc attempt(value: Int) [error] -> Result[Int] {
  assert value != 0
  Ok(value)
}
let result = retry [0ms] { attempt(0)? }
print (result ?? 3)
