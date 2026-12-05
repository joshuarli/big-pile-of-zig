pure items(pick: Int) -> List[Str?] {
  let selected: List[Str?] = if pick == 4 {
    []
  } else if pick == 3 {
    ctx "label" { ["c"] }
  } else {
    ["c", null]
  }
  selected
}

for pick in [4, 3, -4] {
  let selected = items(pick)
  print f"{selected.len()}"
  for item in selected { print (item ?? "null") }
}
