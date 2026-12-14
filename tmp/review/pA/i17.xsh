pure f(v, d) { v ?? d }
let x: List[Int]? = null
print ${f(x, [1]).len()}
