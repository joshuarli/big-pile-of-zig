pure keep(value) { value }
let nullable: List[Str?] = keep([null])
print ${nullable[0] == null}
