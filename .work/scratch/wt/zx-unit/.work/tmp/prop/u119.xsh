pure f(s: Str) -> Int { let x = try {s as Int}; x? }
assert f("4") == 4
