type Row = {url: Str}
proc collect(rows: List[Row]) [] -> List[Str] {
  var seen = []
  rows |> each { |row| seen += [row.url] }
  seen
}
print (collect([{url: "a"}, {url: "b"}]).join(","))
