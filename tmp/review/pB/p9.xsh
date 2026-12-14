error E = Missing(message: Str)
let failure: Result[Int, E] = Err(.Missing(message: "missing"))
print ${failure is Err(E.Missing {message: "missing"})}
