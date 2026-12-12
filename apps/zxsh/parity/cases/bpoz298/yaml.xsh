proc show(text: Str) -> Unit {
  match yaml.decode(text) {
    Ok(v) => print f"ok {json.encode(v)?}"
    Err(e) => print f"err {e.message}"
  }
}
show("")
show("name: worker\nports: [80, 443]\nenabled: true\n")
show("base: &base {name: worker}\napp: {<<: *base, port: 80}\n")
show("a: 1\na: 2\n")
show("!custom value")
test.error_kind(yaml.decode("a: 1\na: 2\n"), "CodecError.DuplicateKey")
test.error_kind(yaml.decode("!custom value"), "CodecError.UnsupportedValue")
proc encoded(value: Any) -> Unit {
  match yaml.encode(value) {
    Ok(v) => print f"encoded [{v}]"
    Err(e) => print f"err {e.message}"
  }
}
encoded({name: "worker", ports: [80, 443], enabled: true})
encoded({z: "true", a: "a: b", n: null})
encoded(["one", "two"])
print (json.encode(codec.decode("yaml", "name: worker\n")?)?)
print (codec.encode("yaml", {name: "worker"})?)
let root = fs.tempdir()?.host_path()?
let file = fp"{root}/value.yaml"
yaml.write(file, {name: "worker"})?
print (json.encode(yaml.read(file)?)?)
for v in ["", "true", "hello", "line\nnext", "-", "a'b", "1"] {
  print (json.encode(yaml.encode(v)?)?)
}
print (json.encode(yaml.encode(1)?)?)
print (json.encode(yaml.encode({})?)?)
print (json.encode(yaml.encode([])?)?)
print (json.encode(yaml.encode({a: "line\nnext", nested: {v: "one\ntwo"}})?)?)
print (json.encode(yaml.encode(["first\nsecond"])?)?)
print (json.encode(yaml.encode({one: 1.0, small: 0.00001, neg: -0.0})?)?)
print (json.encode(yaml.encode({large: 1e20, tiny: 1e-9})?)?)
for v in ["a:b", "a,b", "a[b", "a}b", "a&b", "a*b", "a!b", "a|b", "a>b", "a%b", "a@b", "a`b", "a?b", "a-b", "a #b", "a\"b", " leading", "trailing ", "null", "yes", "no", "off", "~", "2026-10-26"] { print (json.encode(yaml.encode(v)?)?) }
let integer_keys: Map[Int, Str] = {[1]: "x"}
match yaml.encode(integer_keys) {
  Ok(t) => print $t
  Err(e) => print $e.message
}
test.error_kind(yaml.encode(integer_keys), "CodecError.UnsupportedValue")
