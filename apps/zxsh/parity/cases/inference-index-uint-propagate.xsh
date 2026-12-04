pure identity(value: Str) -> Result[Str] { value }
proc page(items, key: Int) { identity(items[key])? }
let values: Map[UInt, Str] = {[0]: "mapped"}
print ${page(values, -1)?}
