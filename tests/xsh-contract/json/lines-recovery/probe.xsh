let lines = codec.decode_all("json", "\n1\nbad\n2\n")? |> collect()
print f"count {lines.len()}"
for item in lines {
  match item {
    Ok(value) => print f"ok {json.encode(value)?}"
    Err(CodecError.Syntax {line: line, value_path: value_path, ..}) => {
      let shown_line = line ?? 0
      let shown_path = value_path ?? "?"
      print f"syntax line={shown_line} path={shown_path}"
    }
    else => print "other"
  }
}
