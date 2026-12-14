pure empty(value) -> Bool { value.is_empty() }
let r: Result[Str, Str] = Ok("")
print ${empty(r)}
