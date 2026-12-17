error E = Bad(message: Str)
proc cleanup() -> Result[Unit, E] { Err(E.Bad(message: "cleanup")) }
proc work(primary: Bool) -> Result[Int, E] {
  defer cleanup()?
  if primary { Err(E.Bad(message: "primary")) } else { 1 }
}
let cleaned = work(false)
match cleaned {
  Ok(value) => { print "ok:" $value }
  Err(E.Bad {message}) => { print "bad:" $message }
}
let failed = work(true)
match failed {
  Ok(value) => { print "ok:" $value }
  Err(E.Bad {message}) => { print "bad:" $message }
}
