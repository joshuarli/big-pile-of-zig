let raw = p"inputs/invalid.bin".read_bytes()?
match raw.utf8() {
  Ok(text) => print "utf8=ok",
  Err(problem) => print "utf8=err",
}
let converted = try { raw as Str }
match converted {
  Ok(text) => print "as-str=ok",
  Err(problem) => print "as-str=err",
}
let invalid_path = Path.parse_bytes(raw)?
let display = invalid_path.display()
print f"display={display}"
let lowered = raw.lower().dump("hex-u8")
print f"bytes-lower={lowered}"
