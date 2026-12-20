proc check(n: Int) [process, time, error] -> Int {
  if n == 0 {
    run sleep 6
  } else { time.sleep(50ms) }
  1 / (n - 1)
}
let _ = [0, 1] |> par-map(jobs: 2) { |n| check(n) }
