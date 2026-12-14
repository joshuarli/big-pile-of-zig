error Failure = Usage | Rejected(url: Str, status: Int)
pure f(v: Failure) -> Str { match v { Failure.Rejected {url} => url, Failure.Usage => "u" } }
print "x"
