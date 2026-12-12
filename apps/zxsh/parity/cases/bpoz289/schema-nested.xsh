type Entry = {name: Str}
let raw: Any = [{name: "ok", extra: 1}]
let stripped = raw.require_stripped(NonEmpty[Entry])?
print (json.encode(stripped)?)
print (raw.require_exact(List[Entry]) is Err(_))
