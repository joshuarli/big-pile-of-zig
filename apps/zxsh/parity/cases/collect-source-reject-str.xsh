pure collect_values(source) { source |> collect }
pure rejected(source: Str) { collect_values(source) }
