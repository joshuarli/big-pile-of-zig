pure keep(value) { value }
let nested: List[List[Str?]] = keep(value: [[null]])
print ${nested[0][0] == null}
