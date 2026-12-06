pure g(x: Int) -> Int { match x { 1 => fail "one"; else => 5 } }
print ${g(2)}
