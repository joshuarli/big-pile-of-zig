pure f(a, b) { a + b }
let n: NonEmpty[Int] = [1]
let r = f([2], n)
print ${r.len()}
