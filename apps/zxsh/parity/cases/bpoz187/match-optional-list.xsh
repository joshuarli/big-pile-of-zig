pure items(pick: Int) -> List[Str?] {
  let selected: List[Str?] = match pick {
    4 => []
    3 => ctx "label" { ["c"] }
    else => [null]
  }
  selected
}

for pick in [4, 3, -4] {
  let selected = items(pick)
  print f"{selected.len()}"
  for item in selected { print (item ?? "null") }
}
