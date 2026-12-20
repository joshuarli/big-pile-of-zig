error Deep = Bottom(message: Str)
proc descend(n: Int) -> Result[Int, Deep] {
  if n == 0 { return Err(Deep.Bottom(message: "bottom")) }
  let _ = descend(n - 1)?
  Ok(0)
}
descend(args[0].parse_int()?)?
