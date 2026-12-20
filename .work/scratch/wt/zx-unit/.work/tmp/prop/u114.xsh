pure f(s: Str) -> Int { s.parse_int()? }
proc g() -> Int { defer { print cleanup }; f("x") }
let bad = try { g() }
assert bad is Err(_)
