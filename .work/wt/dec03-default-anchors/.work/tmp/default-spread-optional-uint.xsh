proc f(x: UInt? = null) -> UInt? { x }
let options = {x: 2}
print ${f(...options) ?? 0}
