pure clamp(x: Int) -> UInt { x }
let rows = [1, -2] |> par-map(jobs: 2) { |x| clamp(x) }
print rows[0]
