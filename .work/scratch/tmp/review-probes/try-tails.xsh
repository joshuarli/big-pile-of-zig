proc wrapped() [error] -> Result[Unit] { assert false }
proc unit_fail() [] -> Result[Unit, Str] { Err("bad") }
let direct: Result[Unit] = try { Ok() }
print (direct is Ok(_))
