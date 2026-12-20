pure f(s: Str) -> Int { s.parse_int()? }
pure g() -> Result[Int] { Ok(f("x")) }
print ${g() is Err(_)}
