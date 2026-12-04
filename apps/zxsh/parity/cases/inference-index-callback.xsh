pure reject(value: Str) -> Result[Str, Str] { Err(value) }
pure identity(value: Str) -> Result[Str] { value }
proc apply(items, key: Int, action) { action(items[key])? }
let failure: Result[Str, Str] = apply(["raw"], 0, reject)
assert failure is Err("raw")
assert apply(["ready"], 0, identity)? == "ready"
