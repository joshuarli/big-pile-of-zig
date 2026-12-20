error E = Bad(message: Str)
proc fail() -> Result[Unit, E] { Err(E.Bad(message: "bad")) }
proc inner() -> Result[Unit, E] {
  defer fail()
  Ok()
}
proc middle() -> Result[Unit, E] {
  defer { inner()? }
  Ok()
}
proc outer() -> Result[Unit, E] {
  defer { middle()? }
  Ok()
}
outer()?
