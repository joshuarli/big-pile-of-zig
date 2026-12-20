pure f(s: Str) -> Int { let a = s.parse_int()?; a }
assert f("1") == 1
