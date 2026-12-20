pure read(s: Bytes) -> Str { s as Str }
assert read(b"hi") == "hi"
let failed = try { read(b"\xff") }
assert failed is Err(_)
