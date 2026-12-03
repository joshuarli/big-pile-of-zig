proc cleanup() [error] {
  let _ = [0] |> par-map(jobs: 2) { |x| 6 / x }
}
proc work() [error] -> Int {
  defer { cleanup() }
  let zero = 0
  8 / zero
}
print work()
