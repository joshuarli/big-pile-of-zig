error Again = again(message: Str)
pure attempt(value: Int) -> Result[Unit, Again] {
  if value == 0 { return Err(Again.again(message: "zero")) }
  Ok(())
}
var count = 0
let result = retry [0ms] { let value = count; count += 1; attempt(value)?; count }
print (result ?? 0)
