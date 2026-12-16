# café
type Row = {name: Str, size: UInt}

pure label(item: Str) -> Str {
  return item.upper()
}

proc build(items: List[Str]) [] -> List[Str] {
  var names: List[Str] = []
  var rows: List[Row] = []
  let item = "value"
  names = names.push(item) # Keep this reason.
  let more = ["second"]
  names = names.extend(more)
  for entry in items {
    names = names.push(label(entry))
    names = names.push(f"{entry}!")
  }
  rows = rows.push({name: item, size: 3})
  print ${rows.len()}
  names
}
