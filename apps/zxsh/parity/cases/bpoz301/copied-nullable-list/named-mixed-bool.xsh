pure keep(value) { value }
let nullable: List[Bool?] = keep(value: [null,true,false])
print ${nullable[0] == null} ${nullable[1] ?? false} ${nullable[2] ?? true}
