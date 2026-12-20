error OuterError = Failed(message: Str)
let r: Result[Unit, ProcessError] = try { run sh -c "exit 7" }
match r { Err(orig) => { let v = Err(orig, cause: OuterError.Failed(message: "why")); v? } else => exit 19 }
