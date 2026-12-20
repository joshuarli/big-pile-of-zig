pure f(value: Str) -> Int { value as Int }
let value = try { f("bad") }
assert value is Err(_)
