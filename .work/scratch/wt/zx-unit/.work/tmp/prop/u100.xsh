pure next(s: Str) -> Int { s as Int + 1 }
print ${next("4")}
let failed = try { next("x") }
assert failed is Err(_)
print caught
print ${next("y")}
