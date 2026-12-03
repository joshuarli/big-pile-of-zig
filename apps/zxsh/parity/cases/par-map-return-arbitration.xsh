pure slow(n: Int) -> Int {
  var i = 0
  while i < 250000 { i += 1 }
  n
}
proc choose() -> Int {
  let values = [1, 2] |> par-map(jobs: 2) { |x|
    return slow(x) when x == 1
    return x when x == 2
    x
  }
  values[0]
}
print ${choose()}
