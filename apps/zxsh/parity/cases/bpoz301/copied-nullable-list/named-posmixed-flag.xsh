pure keep(value, flag) { if flag { value } else { value } }
let nullable: List[Str?] = keep([null], flag: true)
print ${nullable[0] == null}
