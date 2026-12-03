pure choose(value: Int, enabled: Bool) { [value, value] |> reduce-by(sum: enabled) { |item| {key: "all", value: item} } }
let _ = choose(7, false)
