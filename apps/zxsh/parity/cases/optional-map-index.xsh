proc values() -> Map[Str, Int] { ["all"] |> reduce-by(sum: true) { |key| {key, value: 15} } }
pure keep(value: Map[Str, Int]?) -> Map[Str, Int]? { value }
assert keep(values())?["all"] == 15
assert keep(null)?["all"] == null
