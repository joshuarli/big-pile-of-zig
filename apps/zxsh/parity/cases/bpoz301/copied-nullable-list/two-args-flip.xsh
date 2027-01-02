pure keep(flag, value) { if flag { value } else { value } }
let nullable: List[Str?] = keep(value: [null], flag: true)
print ${nullable[0] == null}
