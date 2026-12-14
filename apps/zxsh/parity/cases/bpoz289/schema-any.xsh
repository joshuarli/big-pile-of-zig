let raw: Any = {name: "foo", extra: 3}
let value = raw.require_exact(Any)?
print (json.encode(value)?)
