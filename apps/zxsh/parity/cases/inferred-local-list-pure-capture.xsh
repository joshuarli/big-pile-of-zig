type Row = {url: Str}
pure collect(rows: List[Row]) -> List[Str] {
  var seen = []
  rows |> each { |row| seen += [row.url] }
  seen
}
print (collect([{url: "a"}, {url: "b"}]).join(","))
pure fold_collect() -> List[Int] {
  var seen = []
  let _ = [1, 2] |> fold(0) { |acc, item| seen += [item]; acc + item }
  seen
}
