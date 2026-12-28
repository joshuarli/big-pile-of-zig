pure keep(value, flag: Bool = true) { if flag { value } else { value } }
let nullable: List[Str?] = keep(value: [null])
print ${nullable[0] == null}
