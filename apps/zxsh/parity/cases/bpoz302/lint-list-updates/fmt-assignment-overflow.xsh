proc build(items: List[Str]) [] -> List[Str] {
  var lines: List[Str] = []
  for item in items {
    lines += [
      f"dependency\t{item.upper()}\t{item.lower()}\t{item.trim()}\t{item.upper()}\t{item.lower()}\t{item.trim()}\t{item}",
    ]
    lines += ["short"]
  }

  lines
}
