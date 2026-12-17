error LocalError = Failed(message: Str)
proc unit_fail() [] -> Result[Unit, LocalError] { Err(LocalError.Failed(message: "unit")) }
proc wrapped() [error] -> Result[Unit] { assert false }
let assertion: Result[Unit] = try { assert false }
let failure: Result[Unit, LocalError] = try { unit_fail() }
let result: Result[Unit] = try { wrapped() }
let success: Result[Unit] = try { assert true }
print (assertion is Err(_))
print (failure is Err(LocalError.Failed))
print (result is Err(_))
print (success is Ok(_))
