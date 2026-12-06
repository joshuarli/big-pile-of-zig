proc show(text: Str) -> Unit {
  match ini.decode(text) {
    Ok(v) => print f"ok {json.encode(v)?}"
    Err(e) => print f"err {e.message}"
  }
}
for text in ["a = first\na = second\n", "[s]\na = first\na = second\n", "server = global\n[server]\nhost = worker\n", "a=1\n[s]\nk=v\n[a]\n", "[broken", "[s]x\n", "bare-key\n", " = v\n", "", "x = 1\n[a]\n[b]\nk=v", "a = b\n  c\n\n  d\n", "\u{feff}a = b\n", "a = 'q' x\n", "[a ] ; c\n", "a=1\n[s]\na=2", "a=1\r\nb=2\r\n", "[]\nk=v", "a = \"x\\\"y\"", "a = \"unterminated", "a: b: c", "k = v # not\n", "Host = first\nhost = second\nquoted = \"  value ; # quoted  \"\ncolor = #ff0000\n"] {
  show(text)
}
test.error_kind(ini.decode("a = 1\na = 2\n"), "CodecError.DuplicateKey")
test.error_kind(ini.decode("[broken"), "CodecError.Syntax")
proc encoded(result: Result[Str]) -> Unit {
  match result {
    Ok(t) => print f"ok [{t}]"
    Err(e) => print f"err {e.message}"
  }
}
encoded(ini.encode({"": "x"}))
encoded(ini.encode({"a=b": "x", "a:b": "y"}))
encoded(ini.encode({"a\nb": "x"}))
encoded(ini.encode({a: 1, "": "x"}))
encoded(ini.encode({"": 1}))
encoded(ini.encode({a: true}))
encoded(ini.encode({a: null}))
encoded(ini.encode({a: [b"x"]}))
encoded(ini.encode({a: {b: {c: 1}}, z: b"q"}))
encoded(ini.encode({s: {a: b"bytes"}}))
encoded(ini.encode({a: {x: "1"}, b: "2"}))
encoded(ini.encode({trailing: "x\n"}))
encoded(ini.encode({a: "x\n#y"}))
encoded(ini.encode({a: "x\r\ny"}))
encoded(ini.encode({"a] ;c": {x: "1"}}))
encoded(ini.encode({"\u{feff}a": "1", ";a": "2"}))
encoded(ini.encode({a: ";x", b: "#x", c: "a #b", d: "a;b", e: "'q'", f: "\tx", g: "x\\", h: "x\n\ny", i: " lead", j: "\"q"}))
encoded(ini.encode({"a]b": {name: "w"}, s: {"a[b": "1"}, "[s]": {x: "1"}, "": {y: "2"}, t: {}}))
encoded(ini.encode({}))
test.error_kind(ini.encode({a: 1}), "CodecError.UnsupportedValue")
let root = fs.tempdir()?.host_path()?
let file = fp"{root}/a.ini"
ini.write(file, {Global: "root", server: {Host: "example.test"}})?
print (json.encode(ini.read(file)?)?)
match ini.write(file, {Global: "again"}, overwrite: false) {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message}"
}
test.error_kind(ini.write(file, {Global: "again"}, overwrite: false), "ini-write")
test.error_kind(ini.write(file, {Global: 1}, overwrite: false), "CodecError.UnsupportedValue")
ini.write(file, {Global: "replaced"})?
print (file.read_text()?)
match ini.read(fp"{root}/missing.ini") {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message.ends_with("/missing.ini: No such file or directory (os error 2)")}"
}
test.error_kind(ini.read(fp"{root}/missing.ini"), "fs-read")
fp"{root}/bad.ini".write(b"a = \xff\n")
match ini.read(fp"{root}/bad.ini") {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message}"
}
test.error_kind(ini.read(fp"{root}/bad.ini"), "CodecError.Encoding")
test.error_kind(ini.write(fp"{root}/nodir/x.ini", {a: "1"}), "fs-write")
let config = ini.decode("Global: root\n[server]\nHost = example.test\n")?
print (config.Global.require(Str)?)
print (json.get(config, ["server", "Host"])?.require(Str)?)
