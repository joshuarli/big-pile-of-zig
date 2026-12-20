error OuterError = Failed(message: Str)
let v = Err(ProcessError.NonzeroExit(message: "explicit", status: null), cause: OuterError.Failed(message: "why"))
v?
