error Again = again(message: Str)
pure attempt(value: Int) -> Result[Int, Again] {
  if value == 0 { return Err(Again.again(message: "zero")) }
  Ok(value)
}
var count = 0
let result = retry [0ms] { let value = count; count += 1; attempt(value) }
print (result ?? 0)
print $count
