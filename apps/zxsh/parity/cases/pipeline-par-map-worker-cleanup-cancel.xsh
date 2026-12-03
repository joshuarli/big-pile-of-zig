proc work(x: Int) [error] -> Int {
  if x == 0 {
    defer {
      var i = 0
      while i < 1000000000 { i += 1 }
    }
    return 1
  }
  var i = 0
  while i < 100000 { i += 1 }
  1 / (x - 1)
}
let out = [0, 1] |> par-map(jobs: 2) { |x| work(x) }
print out[0]
