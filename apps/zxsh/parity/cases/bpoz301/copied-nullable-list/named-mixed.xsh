pure keep(value) { value }
let nullable: List[Str?] = keep(value: ["a",null])
print ${nullable[1] == null}
