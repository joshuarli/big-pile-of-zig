pure maximum(value) { [value] |> reduce-by(max: true) { |item| {key: "x", value: item} } }
let failed: Result[Int, Str] = Err("x")
let x = maximum(failed)
let y = x.get("x") ?? failed
