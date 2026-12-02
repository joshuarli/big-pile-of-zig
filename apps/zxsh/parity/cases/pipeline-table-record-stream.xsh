type Row = {name: Str}
stream rows() [] -> Stream[Row] {
  defer { print "closed" }
  print "pull"
  yield {name: "stream"}
}
rows() |> table.print(columns: { print "columns"; ["name"] })
