pure shout(items: List[Str]) -> List[Str] {
  return items |> map { |item| item.upper() } |> collect()
}

proc collect_names(items: List[Str]) [] -> List[Str] {
  var names: List[Str] = []
  names += [(items |> map { |entry| entry.upper() }).join(",")]
  names += shout(items)
  names
}
