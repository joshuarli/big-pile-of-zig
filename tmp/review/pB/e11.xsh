error Failure = Usage : Bad | Rejected(url: Str)
let v: Failure = .Usage("x")
print ${v is Nope}
