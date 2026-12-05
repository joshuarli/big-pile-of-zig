pure collect_values(source) { source |> collect }
pure rejected(source: Any) { collect_values(source) }
