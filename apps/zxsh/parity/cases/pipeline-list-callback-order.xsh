proc step(label: Str, value: Int) [io] -> Int {
  print f"{label}:{value}"
  value + 10
}
let values = [1, 2]
  |> map { |value| step("first", value) }
  |> map { |value| step("second", value) }
  |> collect()
assert values == [21, 22]
