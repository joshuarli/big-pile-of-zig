pure reject(value: Str) -> Result[Str, Str] { Err(value) }
pure accept(value: Str) -> Result[Str, Str] { Ok(value) }
proc page(items, key: Int) { reject(items[key])? }
proc forward(items, key: Int) { page(items, key)? }
proc apply(items, key: Int, action) { action(items[key])? }
let values: Map[UInt, Str] = {[0]: "declined"}
let raw: Result[Str, Str] = apply(["raw"], 0, reject)
let normalized: Result[Str, Error] = page(values, 0)
let forwarded: Result[Str, Error] = forward(values, 0)
let dynamic: Result[Str, Error] = apply(values, 0, reject)
let invalid: Result[Str, Error] = apply(values, -1, reject)
let success: Result[Str, Error] = apply(values, 0, accept)
let raw_again: Result[Str, Str] = apply(["again"], 0, reject)
assert raw is Err("raw")
assert raw_again is Err("again")
assert success is Ok(_)
for failure in [normalized, forwarded, dynamic] {
  if let Err(error) = failure { assert error.message == "declined" } else { assert false }
}
if let Err(error) = invalid { assert error.message == "schema check failed: expected UInt, found Int" } else { assert false }
