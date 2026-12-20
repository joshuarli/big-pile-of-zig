pure fib(n: Int) -> Int {
  if n < 2 { return n }
  fib(n - 1) + fib(n - 2)
}
proc check(n: Int) [error] -> Int {
  if n == 0 { return fib(42) }
  1 / (n - 1)
}
let _ = [0, 1] |> par-map(jobs: 2) { |n| check(n) }
