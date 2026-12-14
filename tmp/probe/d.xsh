proc inner() -> Result[Result[Int]] { Ok(Ok(1)) }
let v = (inner()?)?
print ${v}
