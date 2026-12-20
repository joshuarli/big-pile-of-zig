pure parse_toml(text: Str) -> Result[Map[Str, Any], Error] { toml.decode(text)?.require() }
pure attempt() -> Result[Bool, Error] {
  let data = parse_toml("not toml [")?
  Ok(data.is_empty())
}
pure handle() -> Result[Bool, Error] {
  let attempted = toml.decode("not toml [")
  let report = attempted ?? {
    match . {
      CodecError.Syntax {..} => return Err(.)
      CodecError.DuplicateKey {..} => return Err(.)
      else => {}
    }
    return Ok(false)
  }
  Ok(true)
}
assert handle() is Err(_)
