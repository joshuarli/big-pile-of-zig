proc inner() -> Result[Result[Int]] { Ok(Ok(1)) }
proc outer() -> Result[Int] {
  let v = try { (inner()?)? }
  v
}
print ${outer()?}
