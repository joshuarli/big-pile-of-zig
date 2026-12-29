pure keep(value) { value }
let nullable: List[Str?] = keep([null,"a"])
print ${nullable[0] == null}
