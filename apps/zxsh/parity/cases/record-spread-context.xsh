type Row = {argv: List[Union[Str, Path]]}
pure implicit(row: Row) -> Row { {...row, argv: [p"/head", "word"]} }
pure explicit(row: Row) -> Row { return {...row, argv: [p"/head", "word"]} }
proc main() {
  let row: Row = {argv: ["old"]}
  let expected: List[Union[Str, Path]] = [p"/head", "word"]
  let annotated: Row = {...row, argv: [p"/head", "word"]}
  assert annotated.argv == expected
  assert implicit(row).argv == expected
  assert explicit(row).argv == expected
  var changed: Row = row
  changed = {...row, argv: [p"/head", "word"]}
  assert changed.argv == expected
}
