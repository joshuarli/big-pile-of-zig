pure keep(value) { value }
let input: List[Str?] = [null]
let value: List[Str?] = keep(value:[@input])
print ${value.len()}
