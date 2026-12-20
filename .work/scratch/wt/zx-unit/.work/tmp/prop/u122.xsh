pure f(s: Str) -> Int { s.parse_int()? }
proc g() [error] -> Int { f("x") }
let r = try { g() }
assert r is Err(_)
