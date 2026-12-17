error E = Bad(message: Str)
proc cleanup() -> Result[Unit, E] { Err(E.Bad(message: "cleanup-fail")) }
proc bad() -> Result[Unit, E] { Err(E.Bad(message: "primary")) }
defer cleanup()?
let x = bad()?
print "body"
