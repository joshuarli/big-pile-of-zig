pure identify(value: Result[Any, Error]) -> Str {
  match value {
    Ok(_) => "ok"
    Err(err) => match err {
      CodecError.Syntax {format, input_path, line, column, offset, ..} => json.encode([line, column, offset]) ?? "error"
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
