error Failure = Usage | Rejected(url: Str, status: Int)
pure f(v: Failure) -> Str { match v { Failure.Rejected {url, ..} => url, Failure.Usage {message} => message } }
print ${f(.Usage("hi"))}
print ${f(.Rejected(url: "u", status: 1))}
