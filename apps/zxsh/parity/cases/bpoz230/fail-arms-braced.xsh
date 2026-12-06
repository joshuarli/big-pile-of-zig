proc g(x: Int) { match x { 1 => { fail "one" }; else => { fail "other" } } }
g(2)
