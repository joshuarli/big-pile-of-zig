error Deep = Bottom(message: Str)
proc descend(n: Int) -> Result[Unit, Deep] {
  if n == 0 { return Err(Deep.Bottom(message: "bottom")) }
  defer { descend(n - 1)? }
  Ok()
}
descend(args[0].parse_int()?)?
