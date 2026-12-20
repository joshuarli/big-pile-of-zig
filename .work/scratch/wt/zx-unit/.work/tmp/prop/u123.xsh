pure get(s: Str) -> Path { s as Path }
let r = try { get("a\0b") }
assert r is Err(_)
