error Failure = Usage : Bad | Rejected(url: Str)
pure f(v: Failure) -> Str { match v { is Nope => "bad", else => "x" } }
print ${f(.Usage("x"))}
