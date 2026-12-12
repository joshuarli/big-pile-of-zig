let opaque: Any = p"data"
match yaml.encode(opaque) {
  Ok(v) => print f"ok {v}"
  Err(e) => print f"err {e.message}"
}
test.error_kind(yaml.encode(opaque), "CodecError.UnsupportedValue")
