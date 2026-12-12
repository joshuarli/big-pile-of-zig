type Entry = {name: Str}
let raw: Any = {first: {name: "ok", extra: 1}}
if let Err(problem) = raw.require_exact(Map[Str, Entry]) { print $problem.message }
let empty: Any = null
let maybe: Entry? = empty.require_exact()?
print (maybe == null)
