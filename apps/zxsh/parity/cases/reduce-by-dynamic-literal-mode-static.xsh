let flag = false
let _ = [[1]] |> reduce-by(min: true, sum: flag) { |value| {key: "all", value: value} }
