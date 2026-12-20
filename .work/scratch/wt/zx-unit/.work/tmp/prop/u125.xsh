pure f(v: Result[Bool]) -> Int { if v { return 1 }; 0 }
let bad = try { f(Err(error.failure("no"))) }
assert bad is Err(_)
