proc values() [error] -> Result[Map[Str, Int]] { fail "bad" }
proc key() [io] -> Str { print "key"; "all" }
let _ = values()?[key()]
