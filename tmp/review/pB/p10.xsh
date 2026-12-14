error E = Missing(message: Str)
let failure: Result[Int, E] = Err(.Missing(message: "missing"))
if let Err(.Missing {message}) = failure { print $message }
