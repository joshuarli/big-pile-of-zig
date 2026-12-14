error Failure = Usage | Rejected(url: Str, status: Int)
pure f(v: Failure) -> Str { match v { Failure.Rejected {message, ..} => message, Failure.Usage => "u" } }
print ${f(.Rejected(url: "u", status: 1))}
