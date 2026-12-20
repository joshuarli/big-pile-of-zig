pure f(n: Int) { if n <= 1 { 1 } else { n * f(n - 1) } }
print ${f(3)}
