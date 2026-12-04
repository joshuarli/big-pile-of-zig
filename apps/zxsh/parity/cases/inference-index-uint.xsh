pure identity(value: Str) -> Result[Str] { value }
proc page(items, key: Int) { identity(items[key])? }
proc forward(items, key: Int) { page(items, key)? }
let values: Map[UInt, Str] = {[0]: "mapped"}
assert page(values, 0)? == "mapped"
assert page(values, -1) is Err(_)
assert forward(values, -1) is Err(_)
assert page(["list"], 0)? == "list"
if let Err(error) = page(values, -1) { assert error.message == "schema check failed: expected UInt, found Int" } else { assert false }
