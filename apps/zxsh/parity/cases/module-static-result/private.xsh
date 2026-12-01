pure f(x: Int) -> Result[Int, Error] { Ok(x) }
pure g(x: Int) -> Result[Int] { f(x) }
print ${g(40)? + 2}
