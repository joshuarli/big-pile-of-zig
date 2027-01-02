pure keep(value) { value }
let empty: List[Int] = keep(value: [])
let nullable: List[Str?] = keep(value: [null])
assert empty.len() == 0
assert nullable[0] == null
