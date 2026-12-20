pure identify(value: Result[Any, Error]) -> Str {
  match value {
    Ok(_) => "ok"
    Err(err) => match err {
      CodecError.Syntax {format, input_path, ..} => f"syntax {format} {input_path ?? p"-"}"
      CodecError.DuplicateKey {..} => "duplicate"
      CodecError.Overflow {..} => "overflow"
      else => "other"
    }
  }
}
print ${identify(toml.decode("bad key"))}
print ${identify(toml.decode("a=1\na=2\n"))}
print ${identify(toml.decode("a=inf\n"))}
p"bad.toml".write("bad key")?
print ${identify(toml.read(p"bad.toml"))}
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
