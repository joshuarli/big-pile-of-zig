proc path_of(value: Str) [error] -> Result[Path, Str] {
  let result = try { value as Path }
  if result is Err(_) { return Err("invalid") }
  Ok(p"valid")
}
assert path_of("a\0b") is Err(_)
print "caught"
