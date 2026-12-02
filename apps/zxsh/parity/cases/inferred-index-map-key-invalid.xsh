pure identity(value: Str) -> Result[Str] { value }
proc page(items) { identity(items[0])? }
print page({[false]: "invalid"})
