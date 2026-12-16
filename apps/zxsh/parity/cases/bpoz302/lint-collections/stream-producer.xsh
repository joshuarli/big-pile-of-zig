proc rows(items: List[Str]) [error] -> Result[List[Str]] {
  var out: List[Str] = []

  for item in items {
    if item != "" {
      out = out.push(item)
    }
  }

  return out |> sort-by .
}

let count = rows(["a"])? |> count()
