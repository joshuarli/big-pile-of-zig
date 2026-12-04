pure reject(value: Str) -> Result[Str, Str] { Err(value) }
proc page(items, key: Int) { reject(items[key])? }
let values: Map[UInt, Str] = {[0]: "declined"}
let invalid: Result[Str, Str] = page(values, 0)
