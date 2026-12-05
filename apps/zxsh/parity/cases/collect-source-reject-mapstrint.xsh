pure collect_values(source) { source |> collect }
pure rejected(source: Map[Str, Int]) { collect_values(source) }
