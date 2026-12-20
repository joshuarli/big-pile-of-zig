pure f(r: Result[Int, Str]) { r? }
let v = try { f(Err("no")) }
assert v is Err(_)
