pure f(a, b) { a + b }
let xs: NonEmpty[Int] = [1]
let l: List[Int] = [2]
print ${f(l, xs).len()}
print ${f(xs, xs).len()}
print ${f(l, [3]).len()}
