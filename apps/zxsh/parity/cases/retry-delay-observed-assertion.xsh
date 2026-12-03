proc attempt(value: Int) [error] -> Result[Int] {
  assert value != 0
  Ok(value)
}
var count = 0
let result = retry [0ms] {
  let value = count
  count += 1
  attempt(value)?
}
print (result ?? 3)
print $count
