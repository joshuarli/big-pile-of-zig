proc g(n: Int) [error] -> Result[Int, Error] {
  if n > 1 { Err(error.failure("big"))? }
  if n < 0 {
    Err(error.failure("neg"))?
  }
  Ok(n)
}
print (g(1) ?? -1)
print (g(5) ?? -1)
print (g(-1) ?? -1)
