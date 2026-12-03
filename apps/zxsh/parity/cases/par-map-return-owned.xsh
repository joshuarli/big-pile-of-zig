proc choose(xs: List[Int], jobs: Int) -> Str {
  let values = xs |> par-map(jobs:) { |x|
    return f"found {x}" when x == 2
    f"row {x}"
  }
  values[0]
}
print ${choose([1, 2, 3], 1)}
print ${choose([1, 2, 3], 3)}
print ${choose([4, 5], 2)}
