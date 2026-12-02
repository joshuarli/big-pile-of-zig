let values = [-9223372036854775807 - 1, -1]
let _ = values |> reduce-by(sum: true) { |item| {key: "all", value: {nested: {total: item}}} }
