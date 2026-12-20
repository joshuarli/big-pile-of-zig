pure f(s: Str) -> Str { "local" }
let error = {failure: f}
print (error.failure("abc"))
