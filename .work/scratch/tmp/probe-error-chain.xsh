error Deep = Bottom(message: Str)
proc inner() -> Result[Unit, Deep] { Err(Deep.Bottom(message: "bottom")) }
proc middle() -> Result[Unit, Deep] {
  inner()?
  Ok()
}
proc outer() -> Result[Unit, Deep] {
  middle()?
  Ok()
}
outer()?
