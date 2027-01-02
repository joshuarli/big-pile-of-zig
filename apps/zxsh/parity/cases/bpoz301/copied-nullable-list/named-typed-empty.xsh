pure keep(value) { value }
let value: List[Int] = []
let empty: List[Int] = keep(value: value)
print ${empty.len()}
