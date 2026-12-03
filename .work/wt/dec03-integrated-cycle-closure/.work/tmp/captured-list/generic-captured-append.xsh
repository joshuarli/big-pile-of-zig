pure collect(rows) {
  var seen = []
  rows |> each { |row| seen += [row.url] }
  seen
}
assert collect([{url: "a"}]) == ["a"]
