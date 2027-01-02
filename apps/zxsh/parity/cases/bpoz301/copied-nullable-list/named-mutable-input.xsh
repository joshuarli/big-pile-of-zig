pure keep(value) { value }
var input: List[Str?] = [null]
let value: List[Str?] = keep(value:input)
input += ["a"]
print ${value.len()} ${input.len()}
