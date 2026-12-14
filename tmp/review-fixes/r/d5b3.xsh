pure f(a, b) { a + b }
let xs: NonEmpty[Int] = [1]
print ${f(xs, ["s"]).len()}
