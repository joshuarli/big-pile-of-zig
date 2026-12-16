##! Deferred cleanup refusal fixture.
let message = "captured"
proc captured() [] -> Unit { print $message }
defer captured()
proc failing() [error] { let _ = "bad".parse_int()? }
defer failing()
# preserve helper docs
proc documented() [] -> Unit { print "done" }
defer documented()
proc multiple() [] -> Unit { print "done" }
defer multiple()
multiple()
proc nonfailing() [] -> Unit { print "done" }
proc caller() [] { defer nonfailing() }
caller()
