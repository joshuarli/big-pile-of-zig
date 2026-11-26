let value = yaml.decode("""base: &base {name: worker}
copy: *base
app: {<<: *base, jobs: 2}
""")?
let copy = json.get(value, ["copy", "name"])?.require(Str)?
let merged = json.get(value, ["app", "name"])?.require(Str)?
let jobs = json.get(value, ["app", "jobs"])?.require(Int)?
print f"copy={copy}"
print f"merge={merged}"
print f"jobs={jobs}"
let single = yaml.decode("""%YAML 1.2
---
a: &a {x: 1}
app: {<<: *a, y: 2}
""")?
let explicit = json.get(single, ["app", "x"])?.require(Int)?
print f"explicit merge={explicit}"
test.error_kind(yaml.decode("a: 1\na: 2\n"), "CodecError.DuplicateKey")
print "duplicate key DuplicateKey"
test.error_kind(yaml.decode("base: &base {a: 1}\napp: {<<: *base, a: 2}\n"), "CodecError.DuplicateKey")
print "merge conflict DuplicateKey"
test.error_kind(yaml.decode("a: &a {x: 1}\nb: &b {x: 2}\napp: {<<: [*a, *b]}\n"), "CodecError.DuplicateKey")
print "merge list conflict DuplicateKey"
test.error_kind(yaml.decode("cycle: &cycle [*cycle]"), "CodecError.Syntax")
print "alias cycle Syntax"
test.error_kind(yaml.decode("missing: *missing"), "CodecError.Syntax")
print "undefined alias Syntax"
test.error_kind(yaml.decode("--- 1\n--- 2\n"), "CodecError.Syntax")
print "multiple documents Syntax"
