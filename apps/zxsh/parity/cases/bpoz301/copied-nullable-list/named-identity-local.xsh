pure keep(value) { let copy = value
 copy }
let nullable: List[Str?] = keep(value: [null])
print ${nullable[0] == null}
