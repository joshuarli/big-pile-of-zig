proc values() [error] -> Result[Map[Str, Int]] {
  ["all"] |> reduce-by(sum: true) { |key| {key, value: 15} }
}
let _ = values()?["missing"]
