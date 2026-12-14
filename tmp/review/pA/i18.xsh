pure f(v, d) { v ?? d }
let x: Int? = 4
let y: Int? = null
print ${f(x, 1)} ${f(y, 2)}
let z: Str? = null
print ${f(z, "d")}
