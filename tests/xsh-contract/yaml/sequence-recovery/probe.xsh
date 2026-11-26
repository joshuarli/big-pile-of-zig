let items = codec.decode_all("yaml", "--- 1\n--- [broken\n--- 2\n")? |> collect()
print f"count {items.len()}"
for item in items {
  match item {
    Ok(value) => print f"ok {json.encode(value)?}"
    Err(CodecError.Syntax {..}) => print "syntax"
    else => print "other"
  }
}
