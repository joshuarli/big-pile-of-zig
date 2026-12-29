pure keep(value) { value }
let nullable: List[Int?] = keep(value: [1,null,2])
print ${nullable[0] ?? 0} ${nullable[1] == null} ${nullable[2] ?? 0}
