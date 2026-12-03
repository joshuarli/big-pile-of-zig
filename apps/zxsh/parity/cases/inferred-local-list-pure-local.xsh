type Row = {url: Str}
pure collect(rows: List[Row]) -> List[Str] {
  rows |> map { |row| var seen = []; seen += [row.url]; seen[0] }
}
assert collect([{url: "a"}]) == ["a"]
