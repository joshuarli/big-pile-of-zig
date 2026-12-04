pure item(flag: Bool) -> Union[Int, Str] { if flag { 1 } else { "a" } }
pure reduce(values, enabled: Bool) { values |> reduce-by(min: enabled) { |item| {key: "all", value: item} } }
let _ = reduce([item(true), item(false)], true)
