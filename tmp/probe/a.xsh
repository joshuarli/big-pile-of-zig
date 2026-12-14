proc inner() -> Result[Result[Int]] { Ok(Ok(1)) }
proc outer() -> Result[Int] {
  let v = (inner()?)?
  Ok(v)
}
print ${outer()?}
