pure choose(value: Str, enabled: Bool) { [value, value] |> reduce-by(sum: enabled) { |item| {key: "all", value: item} } }
let _ = choose("x", true)
