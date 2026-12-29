let value = json.decode("[7, \"kernel\"]")?
let selected = if let [count is Int, name is Str] = value { f"{count + 1}:{name.upper()}" } else { "other" }
assert selected == "8:KERNEL"
assert value is [_ is Int, _ is Str]
assert ! (value is [_ is Str, _ is Int])
let scalar = json.decode("7")?
assert ! (scalar is [..])
print "ok"
