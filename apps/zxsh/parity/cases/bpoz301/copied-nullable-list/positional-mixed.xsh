pure keep(value) { value }
let nullable: List[Str?] = keep(["a",null])
print ${nullable[1] == null}
