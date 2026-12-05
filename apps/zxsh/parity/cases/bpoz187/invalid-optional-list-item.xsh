let selected: List[Str?] = match 3 {
  4 => []
  3 => ctx "label" { [42] }
  else => [null]
}
print f"{selected.len()}"
