proc show_item(row) [] -> Unit {
  [row] |> table.print(columns: ["name", "hidden"])
}
proc show_list(rows) [] -> Unit {
  rows |> table.print()
}
show_item({name: "item", extra: [1, 2]})
show_list([{name: "first", count: 2}])
show_list([{name: "second", on: true}])
