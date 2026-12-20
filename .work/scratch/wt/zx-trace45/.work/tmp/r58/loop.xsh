proc check(n: Int) [error] -> Int {
  if n == 0 {
    var i = 0
    while i < 1000000000 { i += 1 }
  }
  1 / (n - 1)
}
let _ = [0, 1] |> par-map(jobs: 2) { |n| check(n) }
