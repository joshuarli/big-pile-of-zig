pure parse_toml(text: Str) -> Result[Map[Str, Any], Error] { toml.decode(text)?.require() }
pure attempt() -> Result[Bool, Error] {
  let data = parse_toml("not toml [")?
  Ok(data.is_empty())
}
pure handle() -> Result[Bool, Error] {
  let attempted = attempt()
  let report = attempted ?? {
    match . {
      CodecError.Syntax {..} => return Err(.)
      CodecError.DuplicateKey {..} => return Err(.)
      else => {}
    }
    false
  }
  Ok(report)
}
assert handle() is Err(_)
