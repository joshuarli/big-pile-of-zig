error Failure = Usage | Rejected(url: Str, status: Int)
pure f(v: Failure) -> Str { match v { Failure.Rejected {status: 1, ..} => "a", Failure.Rejected {status: 1, ..} => "b", else => "u" } }
print ${f(.Rejected(url: "u", status: 1))}
