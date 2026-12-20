let text = r"""{"z":[],"entries":[{},{"x":{"z":1,"a":2}}],"a":0}"""
assert json.declared_keys(text)? == ["z", "entries", "a"]
assert json.declared_keys(text, path: ["entries", 1, "x"])? == ["z", "a"]
let indexes = [0]
assert json.declared_keys("[{}]", indexes)?.len() == 0
let names = ["missing"]
if let Err(.Schema {value_path, ..}) = json.declared_keys(text, names) {
  assert value_path == "missing"
} else { assert false }
if let Err(.Schema {value_path, ..}) = json.declared_keys(text, ["entries", -1]) {
  assert value_path == "entries[-1]"
} else { assert false }
test.error_kind(json.declared_keys(r"""{"a":{},"b":{"x":1,"\u0078":2}}""", ["a"]), "CodecError.DuplicateKey")
test.error_kind(json.declared_keys("{} false"), "CodecError.Syntax")
print keys
