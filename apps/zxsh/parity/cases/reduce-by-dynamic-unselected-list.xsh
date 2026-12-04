pure reduce(values, min: Bool) {
  values |> reduce-by(min: min, sum: !min) { |value| {key: "all", value: value} }
}
let rows = reduce([[1]], false)
print ${rows["all"].len()}
