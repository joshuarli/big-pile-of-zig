pure f(v, d) { v ?? d }
let r: Result[Int, Str] = Err("x")
print ${f(r, 5)}
let s: Result[Int] = Ok(3)
print ${f(s, 5)}
