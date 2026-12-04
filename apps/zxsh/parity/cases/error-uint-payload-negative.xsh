error Failure = Rejected(message: Str, code: UInt)
proc make(count: Int) -> Result[Unit, Failure] { Err(Failure.Rejected("failed", count)) }
print "before"
let result = make(-2)
print "after"
