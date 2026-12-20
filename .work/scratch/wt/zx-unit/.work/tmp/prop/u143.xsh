pure f(s: Str) -> Int { s.parse_int()? }
proc g() -> Result[Int] { let failed = try { f("x") }; assert failed is Err(_); Ok(1) }
assert g()? == 1
