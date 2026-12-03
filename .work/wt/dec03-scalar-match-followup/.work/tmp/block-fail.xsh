error Bad = Issue
proc bound(x: Int) -> Result[Unit, Bad] { match x { 0 => Err(Bad.Issue("stop")), else => { print "done" } } }
assert bound(1) is Ok(_)
assert bound(0) is Err(_)
