pure f(v, d) { v ?? d }
let x: Str? = null
let y: Str? = "q"
print ${f(x, y) ?? "none"}
