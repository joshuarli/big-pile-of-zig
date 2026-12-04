pure reduce(values, min: Bool) {
  values |> reduce-by(min: min) { |value| {key: "all", value: value} }
}
let _ = reduce([0.0 / 0.0], true)
