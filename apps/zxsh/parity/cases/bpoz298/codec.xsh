proc show(label: Str, r: Result[Any]) -> Unit {
  match r {
    Ok(v) => print f"{label} ok {json.encode(v) ?? "?"}"
    Err(e) => print f"{label} err {e.message}"
  }
}
proc text(label: Str, r: Result[Str]) -> Unit {
  match r {
    Ok(v) => print f"{label} ok [{v}]"
    Err(e) => print f"{label} err {e.message}"
  }
}
show("d1", codec.decode("json", "{\"a\": 1}"))
show("d2", codec.decode("ini", "a = 1\n[s]\nb = 2\n"))
show("d3", codec.decode("csv", "a,b\n1,2\n"))
show("d4", codec.decode("tsv", "a\tb\n1\t\\N\n"))
show("d5", codec.decode("cbor", ""))
show("d6", codec.decode("JSON", "1"))
show("d7", codec.decode("json", "{"))
show("d8", codec.decode("ini", "a=1\na=2"))
show("d9", codec.decode_bytes("json", b"[1]"))
show("d10", codec.decode_bytes("json", b"\xff"))
show("d11", codec.decode_bytes("csv", b"a\n\xff\n"))
show("d12", codec.decode_bytes("ini", b"a=\xff"))
show("d13", codec.decode_bytes("cbor", b"1"))
text("e1", codec.encode("json", {a: [1, 2]}))
text("e2", codec.encode("ini", {a: "1", s: {b: "2"}}))
text("e3", codec.encode("csv", [{a: "1"}]))
text("e4", codec.encode("tsv", [{a: "x\ty"}]))
text("e5", codec.encode("ini", [1]))
text("e6", codec.encode("ini", "s"))
text("e7", codec.encode("msgpack", 1))
text("e8", codec.encode("json", b"x"))
text("e9", codec.encode("csv", {a: 1}))
text("e10", codec.encode_all("json", [1, {a: 2}, "x"]))
text("e11", codec.encode_all("csv", [{a: "1"}, {a: "2"}]))
text("e12", codec.encode_all("tsv", [["1", "2"], ["3", "4"]]))
text("e13", codec.encode_all("ini", [{a: "1"}]))
text("e14", codec.encode_all("json", []))
text("e15", codec.encode_all("csv", [{a: "1"}, {b: "2"}]))
text("e16", codec.encode_all("csv", []))
match codec.encode_bytes("json", {a: 1}) {
  Ok(b) => print f"b1 {b.len()}"
  Err(e) => print f"b1 err {e.message}"
}
match codec.encode_all_bytes("json", [1, 2]) {
  Ok(b) => print f"b2 {b.len()}"
  Err(e) => print f"b2 err {e.message}"
}
match codec.encode_all_bytes("toml", [1]) {
  Ok(b) => print f"b3 {b.len()}"
  Err(e) => print f"b3 err {e.message}"
}
print (json.encode(codec.formats())?)
let root = fs.tempdir()?.host_path()?
let f = fp"{root}/v.json"
match codec.write("json", f, {a: 1}) {
  Ok(_) => print "w1 ok"
  Err(e) => print f"w1 err {e.message}"
}
match codec.write("json", f, {a: 2}) {
  Ok(_) => print "w2 ok"
  Err(e) => print f"w2 err {e.message.ends_with("File exists (os error 17)")}"
}
let opaque: Any = p"data"
match codec.write("json", f, opaque, overwrite: true) {
  Ok(_) => print "w3 ok"
  Err(e) => print f"w3 err {e.message}"
}
match codec.write("ini", f, [1], overwrite: true) {
  Ok(_) => print "w4 ok"
  Err(e) => print f"w4 err {e.message}"
}
match codec.write("cbor", f, 1, overwrite: true) {
  Ok(_) => print "w5 ok"
  Err(e) => print f"w5 err {e.message}"
}
show("r1", codec.read("json", f))
show("r2", codec.read("cbor", f))
match codec.read("json", fp"{root}/missing.json") {
  Ok(_) => print "r3 ok"
  Err(e) => print f"r3 err {e.message.ends_with("/missing.json: No such file or directory (os error 2)")}"
}
match codec.read("yaml", fp"{root}/missing.yaml") {
  Ok(_) => print "r5 ok"
  Err(e) => print f"r5 err {e.message.ends_with("/missing.yaml: No such file or directory (os error 2)")}"
}
fp"{root}/bad".write(b"\xff")
show("r4", codec.read("json", fp"{root}/bad"))
test.error_kind(codec.read("json", fp"{root}/missing.json"), "fs-read")
test.error_kind(codec.write("json", f, {a: 3}), "fs-write")
test.error_kind(codec.decode("cbor", ""), "CodecError.UnsupportedFormat")
test.error_kind(codec.encode("ini", [1]), "CodecError.UnsupportedValue")
print (f.read_text()?)
