pure f(s: Str) -> Int { s.parse_int()? }
let bad = try { f("x") }
if let Err(e) = bad { print $e.message }
