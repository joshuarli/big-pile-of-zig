pure f(a, b) { a + b }
let xs: NonEmpty[Int] = [1]
let ys: NonEmpty[Int] = [2]
print ${f(xs, [2]).len()}
