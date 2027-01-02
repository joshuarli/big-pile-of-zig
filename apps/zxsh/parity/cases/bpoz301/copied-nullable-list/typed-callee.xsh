pure keep(value: List[Str?]) -> List[Str?] { value }
let nullable: List[Str?] = keep(value: [null])
print ${nullable[0] == null}
