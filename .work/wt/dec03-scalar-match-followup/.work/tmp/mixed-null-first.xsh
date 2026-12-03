pure kind(a) -> Int { match a { null => 0, 1 => 1, else => 2 } }
assert kind(null) == 0
assert kind(1) == 1
assert kind(2) == 2
