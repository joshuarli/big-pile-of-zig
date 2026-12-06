pure f(n: Int) -> Int {
  let v = if n > 0 { if n > 5 { 1 } else { return 2 } } else { 3 }
  v * 10
}
print ${f(9)} ${f(1)} ${f(-1)}
