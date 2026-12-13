proc show(format: Str, source: Str) -> Unit {
  let zero: UInt = 0
  for item in codec.decode_all(format, source)? {
    match item {
      Ok(v) => print f"{format} ok {json.encode(v)?}"
      Err(.Syntax {message, line, column, offset, value_path, ..}) => {
        let location = f"{line ?? zero}:{column ?? zero}:{offset ?? zero}"
        print f"{format} err {message} {location} {value_path ?? "-"}"
      }
      Err(e) => print f"{format} err {e.message}"
    }
  }
}
show("json", "\n1\nbad\n2\n")
show("csv", "a,b\n1,2\nwrong\n3,4\n")
show("tsv", "a\tb\n1\t2\n3\t4\n")
show("yaml", "--- 1\n--- [broken\n--- 2\n")
show("csv", "a,a\n1,2\n")
test.error_kind(codec.decode_all("toml", "a=1"), "CodecError.UnsupportedFormat")
test.error_kind(codec.decode_all_bytes("ini", b"a=1"), "CodecError.UnsupportedFormat")
let root = fs.tempdir()?.host_path()?
let file = fp"{root}/values.jsonl"
file.write("1\n2\n")
for item in codec.read_all("json", file)? { print f"file {json.encode(item?)?}" }
for item in codec.decode_all_bytes("json", b"1\n2\n")? { print f"bytes {json.encode(item?)?}" }
for item in codec.decode_all_bytes("json", b"1\n\xff\n2\n")? {
  match item {
    Ok(v) => print f"mixed {json.encode(v)?}"
    Err(.Encoding {offset, value_path, ..}) => {
      let shown = value_path ?? "-"
      print f"encoding {offset == 2} {shown}"
    }
    Err(e) => print f"unexpected {e.message}"
  }
}
for item in codec.read_all("json", file)? { print f"early {json.encode(item?)?}"; break }
for item in codec.read_all("json", file)? { print f"again {json.encode(item?)?}" }
show("yaml", "  \n# comment\n")
show("yaml", "---\n--- 2\n...\n# trailing comment\n")
for item in codec.decode_all_bytes("yaml", b"--- 1\n--- \xff\n--- 3\n")? {
  match item {
    Ok(v) => print f"yaml mixed {json.encode(v)?}"
    Err(.Encoding {offset, value_path, ..}) => print f"yaml encoding {offset == 10} {value_path ?? "-"}"
    Err(e) => print f"unexpected {e.message}"
  }
}
show("csv", "\u{feff}a,b\r\n\"line one\nline two\",ok\r\nlast,row")
show("tsv", "a\tb\n\"literal quotes\"\t\\N\n")
let opened = codec.read_all("json", p"not-present.jsonl")
if let Err(e) = opened { print $e.message }
let consumed: Result[Unit] = try {
  for item in codec.read_all("json", p".")? { let _ = item? }
}
if let Err(e) = consumed { print $e.message }
show("json", "truz\n{\"a\":}\n1e\n01\n\"\\x\"\n\"unterminated\n{\"a\" 2}\n[1 2]\n[1}\n3\n")
show("csv", "a,b\n\"line\nbad\"x,ok\n1,é\"bad\n3,4")
show("csv", "\u{feff}a,b\r1\r2,ok")
