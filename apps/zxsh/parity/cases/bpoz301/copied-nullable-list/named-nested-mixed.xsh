pure keep(value) { value }
let nested: List[List[Str?]] = keep(value: [["a",null],[],[null]])
print ${nested[0][1] == null} ${nested[1].len()} ${nested[2][0] == null}
