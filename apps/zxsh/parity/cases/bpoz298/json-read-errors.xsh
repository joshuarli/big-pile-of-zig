p"bad.json".write("{\"a\": 1,}")
p"dup.json".write("{\"a\": 1, \"a\": 2}")
p"empty.json".write("")
p"utf.json".write(b"\"\xff\"")
p"big.json".write("123456789012345678901234567890")
p"two.json".write("1 2")
for name in ["bad.json", "dup.json", "empty.json", "utf.json", "big.json", "two.json", "missing.json"] {
  match json.read(Path(name)) {
    Ok(v) => print f"ok {json.encode(v)?}"
    Err(e) => print f"err {e.message}"
  }
}
test.error_kind(json.read(p"missing.json"), "fs-read")
test.error_kind(json.read(p"bad.json"), "CodecError.Syntax")
test.error_kind(json.read(p"dup.json"), "CodecError.DuplicateKey")
test.error_kind(json.read(p"utf.json"), "CodecError.Encoding")
test.error_kind(json.read(p"big.json"), "CodecError.Overflow")
test.error_kind(json.write(p"nodir/x.json", 1), "fs-write")
match json.write(p"nodir/x.json", {a: 1}) {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message.ends_with("/nodir/x.json: No such file or directory (os error 2)")}"
}
let opaque: Any = json.decode("[1]")?
match json.write(p"o.json", opaque) {
  Ok(_) => print (p"o.json".read_text()?)
  Err(e) => print f"err {e.message}"
}
let failed = json.read(p"bad.json")?
