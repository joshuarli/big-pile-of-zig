proc g(flag: Bool) { if flag { match flag { true => fail "t"; else => print "f" } } }
g(false)
g(true)
