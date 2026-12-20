pure f(value: Str) -> Int { value as Int }
let values = ["4","x"] |> par-map(jobs: 2) { |text| f(text) }
print $values
