proc observe() -> Bool { print "SIDE EFFECT"; true }
pure selected() -> Int { match 1 { value if observe() => value, else => 0 } }
proc main() { print "BEFORE"; print ${selected()} }
