type Error = Int
pure f() -> Result[Int, Error] { Ok(3) }
print ${f()?}
