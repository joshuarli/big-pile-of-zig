nominal type N = {a: Int}
type Plain = {a: Int}
let v: Any = {a: 1}
print ${v is N}
let w: Any = [{a: 1}]
print ${w is List[N]}
print ${v is Plain}
