proc g(x: Int) -> Unit { match x { 1 => fail "one"; else => fail "other" } }
g(1)
