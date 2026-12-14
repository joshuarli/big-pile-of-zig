error Failure = Usage | Rejected(url: Str, status: Int)
pure f(v: Failure) -> Str { match v { Failure.Rejected {nope} => "busy", Failure.Usage => "u" } }
print "x"
