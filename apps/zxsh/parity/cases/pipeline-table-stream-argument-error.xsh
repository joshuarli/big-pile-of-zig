type Row = {name: Str}
proc show(items) [error] -> Unit {
  items |> table.print(columns: { print "columns"; ["name"] })
}
stream rows() [] -> Stream[Row] {
  defer { print "closed" }
  print "pull"
  yield {name: "stream"}
}
show([{name: "list", extra: true}])
show(rows())
