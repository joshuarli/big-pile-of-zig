proc n(s: Str) [error] -> Int { s.parse_uint()? }
let failed: Result[Int] = try { n("-1") }
assert failed is Err(_)
