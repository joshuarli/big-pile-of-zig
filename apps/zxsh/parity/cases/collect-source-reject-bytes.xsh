pure collect_values(source) { source |> collect }
pure rejected(source: Bytes) { collect_values(source) }
