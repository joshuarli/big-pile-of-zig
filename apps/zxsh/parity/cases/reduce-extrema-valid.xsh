pure minimum(value) { [value, value] |> reduce-by(min: true) { |item| {key: "x", value: item} } }
pure maximum(value) { [value, value] |> reduce-by(max: true) { |item| {key: "x", value: item} } }
assert (minimum(4).get("x") ?? 0) == 4
assert (maximum("a").get("x") ?? "") == "a"
