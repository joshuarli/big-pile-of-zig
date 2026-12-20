pure items(flag: Bool) -> List[Str] {
  let rows = if flag { ["a"] } else { let _ = flag; [] }
  rows
}
assert items(false) == []
