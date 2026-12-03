proc attempt(value: Int = { assert false; 1 }) [error] -> Result[Int] {
  Ok(value)
}
let result = retry [0ms] { attempt()? }
print (result ?? 3)
