pure keep(value) { value }
let nullable: List[Str?] = keep(value: [null])
print ${nullable[0] == null}
