pure capture(value) -> Str { let result = try { value as Str }; result ?? "invalid" }
assert capture(b"ok") == "ok"
assert capture(b"\xff") == "invalid"
assert capture(b"\xc3") == "invalid"
