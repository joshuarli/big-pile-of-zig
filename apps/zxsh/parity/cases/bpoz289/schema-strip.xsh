type Entry = {name: Str}
let raw: Any = {name: "ok", extra: 1}
let item: Entry = raw.require_stripped()?
print (json.encode(item)?)
print (json.encode(raw)?)
