let totals = [1, 2] |> reduce-by(sum: true) { |item|
  Ok({key: "total", value: item})
}
