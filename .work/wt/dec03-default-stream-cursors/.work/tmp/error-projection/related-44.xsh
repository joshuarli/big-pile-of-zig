pure keep(value) { value }
let result: List[Str?] = keep(value: [null])
assert result[0] == null
