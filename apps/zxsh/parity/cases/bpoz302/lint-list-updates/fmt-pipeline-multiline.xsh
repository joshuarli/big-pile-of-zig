proc collect_names(items: List[Str]) [] -> List[Str] {
  let mapped = items |> map { |item|
    item.upper()
  }
  mapped
}
