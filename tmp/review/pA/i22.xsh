pure f(a, b) { a + b }
let n: NonEmpty[Int] = [1]
let r = f(n, [2])
print ${r.len()}
