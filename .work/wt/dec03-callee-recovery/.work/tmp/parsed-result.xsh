proc parsed(value: Str) [error] -> Result[Int] { Ok(value.parse_int()?) }
let failed = try { parsed("bad") }
let inner = failed?
assert inner is Err(_)
