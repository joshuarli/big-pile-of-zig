proc show(text: Str) -> Unit {
  match toml.decode(text) {
    Ok(v) => print f"ok {json.encode(v)?}"
    Err(e) => print f"err {e.message}"
  }
}
show("")
show("title = \"example\"\nratio = 1.0\n[[services]]\nname = \"worker\"\nport = 8080\n")
show("a = 1\na = 2\n")
show("when = 2026-10-26\n")
test.error_kind(toml.decode("a = 1\na = 2\n"), "CodecError.DuplicateKey")
assert json.encode(toml.decode("when = 2026-10-26\n")?)? == "{\"when\":\"2026-10-26\"}"
proc encoded(value: Any) -> Unit {
  match toml.encode(value) {
    Ok(v) => print f"encoded [{v}]"
    Err(e) => print f"err {e.message}"
  }
}
encoded({name: "worker", ratio: 1.0, ports: [80, 443]})
encoded({missing: null})
print (json.encode(toml.declared_keys("[a.b]\nx = 1\n[c]\ny = 2\n[a.d]\nz = 3\n")?)?)
print (json.encode(toml.declared_keys("[a.b]\nx = 1\n[c]\ny = 2\n[a.d]\nz = 3\n", ["a"])?)?)
print (json.encode(codec.decode("toml", "name = \"worker\"\n")?)?)
print (codec.encode("toml", {name: "worker"})?)
let root = fs.tempdir()?.host_path()?
let file = fp"{root}/value.toml"
toml.write(file, {name: "worker"})?
print (json.encode(toml.read(file)?)?)
encoded({z: "hello\nworld", a: "quote\"slash\\", n: -0.0})
encoded({data: b"x"})
encoded({config: {empty: null}})
encoded({nested: {x: 1}, ports: [80, 443]})
encoded({services: [{name: "worker"}, {name: "api"}]})
for selected in [["missing"], ["x"]] {
  match toml.declared_keys("x = 1\n", selected) {
    Ok(v) => print f"ok {json.encode(v)?}"
    Err(e) => print f"err {e.message}"
  }
}
test.error_kind(toml.declared_keys("x = 1\n", ["missing"]), "CodecError.Schema")
encoded({large: 1e20, tiny: 1e-9})
show("[a]\nx=1\n[a]\ny=2\n")
show("a=1\n[a]\nx=2\n")
show("a=1\na.b=2\n")
for duplicate in ["[a]\nx=1\n[a]\ny=2\n", "a=1\n[a]\nx=2\n", "a=1\na.b=2\n"] { test.error_kind(toml.decode(duplicate), "CodecError.DuplicateKey") }
