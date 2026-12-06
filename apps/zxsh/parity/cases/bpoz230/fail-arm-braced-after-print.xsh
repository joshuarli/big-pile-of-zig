proc g(x: Int) { match x { 1 => { print "a"; fail "one" }; else => print "b" } }
g(2)
g(1)
