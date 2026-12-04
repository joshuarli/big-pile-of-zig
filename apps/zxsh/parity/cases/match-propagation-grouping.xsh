pure f(x: Int) -> Result[Int] { Ok(x) }
proc g() [error] -> Result[Int] {
  let v = match f(1) {
    Ok(v) => Ok(v)
    Err(e) => Err(e)
  }?
  v
}
print ${g()?}
