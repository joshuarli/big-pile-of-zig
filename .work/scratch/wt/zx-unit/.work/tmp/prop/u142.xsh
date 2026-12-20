pure f(s: Str) -> Int { s.parse_int()? }
proc g() -> Result[Int] { defer { print cleanup }; Ok(f("x")) }
let bad = try { g() }
assert bad is Err(_)
