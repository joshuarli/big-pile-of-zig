pure kind(a) -> Int { match a { 1 => 1, null => 0, else => 2 } }
assert kind(null) == 0
assert kind(1) == 1
assert kind(2) == 2
