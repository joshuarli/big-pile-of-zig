error Declined = Text
pure reject(value: Str) -> Result[Str, Declined] { Err(Declined.Text(value)) }
proc page(items, key: Int) { reject(items[key])? }
let values: Map[UInt, Str] = {[0]: "nominal"}
let raw: Result[Str, Declined] = page(["typed"], 0)
let normalized: Result[Str, Error] = page(values, 0)
let invalid: Result[Str, Error] = page(values, -1)
if let Err(error) = raw { assert error.message == "typed" } else { assert false }
if let Err(error) = normalized { assert error.message == "nominal" } else { assert false }
if let Err(error) = invalid { assert error.message == "schema check failed: expected UInt, found Int" } else { assert false }
