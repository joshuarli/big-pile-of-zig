pure keep(value) { value }
let nullable: List[Str?] = keep(value: [null,null])
print ${nullable.len()}
