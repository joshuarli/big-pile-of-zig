pure minimum(value) { [value] |> reduce-by(min: true) { |item| {key: "x", value: item} } }
let failed: Result[Int, Str] = Err("x")
let x = minimum(failed) + 1
