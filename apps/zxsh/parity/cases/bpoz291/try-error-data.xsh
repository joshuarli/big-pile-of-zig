error LocalError = Failed(message: Str)
let value = try { Err(LocalError.Failed(message: "nested")) }
