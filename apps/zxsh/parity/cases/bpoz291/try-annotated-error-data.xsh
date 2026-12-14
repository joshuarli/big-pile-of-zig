error LocalError = Failed(message: Str)
let value: Result[Result[Int, LocalError]] = try { Err(LocalError.Failed(message: "nested")) }
print (value? is Err(LocalError.Failed))
