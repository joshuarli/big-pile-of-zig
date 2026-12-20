pure f(r: Result[Unit]) -> Int { r; 1 }
let failed = try { f(Err(error.failure("no"))) }
assert failed is Err(_)
