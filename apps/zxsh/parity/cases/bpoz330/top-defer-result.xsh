error E = Bad(message: Str)
proc cleanup() -> Result[Unit, E] { Err(E.Bad(message: "cleanup-fail")) }
defer cleanup()?
print "body"
