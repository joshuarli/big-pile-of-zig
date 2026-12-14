error Failure = Usage : Bad | Rejected(url: Str)
pure f(v: Failure) -> Str { match v { is Bad => "bad" } }
print ${f(.Usage("x"))}
