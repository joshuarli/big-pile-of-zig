proc main() {
  let rows = [[1, 2], [3]]
  let padded = rows |> map [.len(), [7, 8] |> count()]
  print f"{padded.len()} {padded[0][0]} {padded[0][1]} {padded[1][0]} {padded[1][1]}"
}
