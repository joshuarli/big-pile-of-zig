pure rows(pick: Int) -> List[List[Str?]] {
  let selected: List[List[Str?]] = match pick {
    4 => [[]]
    3 => ctx "match" { [["c"], []] }
    else => if pick < 0 { ctx "if" { [["d"]] } } else { [[null]] }
  }
  selected
}

for pick in [4, 3, -4, 0] {
  let selected = rows(pick)
  print f"{selected.len()}"
  for row in selected {
    print f"{row.len()}"
    for item in row { print (item ?? "null") }
  }
}
