proc ignore(value) { let _ = value }
assert ignore(4) == Ok()
assert ignore("word") == Ok()
