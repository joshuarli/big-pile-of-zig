error Failure = Usage | Rejected(url: Str, status: Int)
pure f(v: Failure) -> Str { match v { Failure.Rejected {status: "x", ..} => "s", else => "u" } }
print "x"
