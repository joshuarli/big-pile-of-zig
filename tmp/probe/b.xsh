proc inner() -> Result[Result[Int]] { Ok(Ok(1)) }
proc outer() -> Result[Int] {
  let r = inner()
  let v = (r?)?
  Ok(v)
}
print ${outer()?}
