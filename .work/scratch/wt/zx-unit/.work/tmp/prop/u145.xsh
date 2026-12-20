pure f(r: Result[Int, Str]) -> Int { r? }
let x = try { f(Err("x")) }
if let Err(e) = x { print $e.kind $e.message }
