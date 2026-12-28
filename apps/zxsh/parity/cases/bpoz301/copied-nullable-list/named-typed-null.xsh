pure keep(value) { value }
let value: List[Str?] = [null]
let nullable: List[Str?] = keep(value: value)
print ${nullable[0] == null}
