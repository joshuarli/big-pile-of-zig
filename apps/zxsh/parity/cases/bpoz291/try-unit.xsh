error LocalError = Failed(message: Str)
proc unit_fail() [] -> Result[Unit, LocalError] { Err(LocalError.Failed(message: "unit")) }
let assertion: Result[Unit] = try { assert false }
let failure: Result[Unit, LocalError] = try { unit_fail() }
let success: Result[Unit] = try { assert true }
print (assertion is Err(_))
print (failure is Err(LocalError.Failed))
print (success is Ok(_))
