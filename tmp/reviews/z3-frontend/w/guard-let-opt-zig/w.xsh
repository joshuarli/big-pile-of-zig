proc f(x: Int?) -> Int {
  guard let y = x else { return 0 }
  y
}
print ${f(null)} ${f(4)}
