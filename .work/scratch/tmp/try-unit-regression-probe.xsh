error LocalError = Failed(message: Str)
proc check() [error] -> Unit { assert false }
proc wrapped() [error] -> Result[Unit] { assert false }
proc unit_fail() [] -> Result[Unit, LocalError] { Err(LocalError.Failed(message: "unit")) }
let direct: Result[Unit] = try { check() }
let result: Result[Unit] = try { wrapped() }
let failure: Result[Unit, LocalError] = try { unit_fail() }
let success: Result[Unit] = try { assert true }
print ${direct is Err(_)} ${result is Err(_)} ${failure is Err(LocalError.Failed)} ${success is Ok(_)}
