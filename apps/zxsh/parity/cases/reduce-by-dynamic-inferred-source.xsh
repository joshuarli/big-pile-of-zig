pure reduce(values, sum: Bool, min: Bool) {
  values |> reduce-by(sum: sum, min: min) { |value| {key: "all", value: value} }
}
assert reduce([2, 3], true, false)["all"] == 5
assert reduce([2, 3], false, true)["all"] == 2
assert reduce([2.5, 1.5], true, false)["all"] == 4.0
pure total(values) {
  values |> reduce-by(sum: true) { |value| {key: "all", value: value} }
}
assert total([2, 3])["all"] == 5
print "ok"
