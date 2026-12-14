error Failure = Usage : Bad | Rejected(url: Str)
let v: Result[Int, Failure] = Err(.Usage("x"))
print ${v is Err(Failure.Usage)}
print ${v is Err(.Rejected {url: "x"})}
