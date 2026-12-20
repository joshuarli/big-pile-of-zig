proc f() -> Result[Int] { fail "x" if false; Ok(3) }
print ${f()?}
