pure read(r: Result[Int, Str]) -> Int { r? }
let failed = try { read(Err("msg")) }
assert failed is Err(_)
