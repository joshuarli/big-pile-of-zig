type Row = {name: Str, number: Int}
proc show(rows: List[Row]) [] -> Unit {
  rows |> table.print(columns: ["name", "number", "absent"])
}
show([{name: "alpha", number: 123}, {name: "雪", number: 4}])
show([])

pure default_columns() -> Unit {
  [{name: "line\nwith\ttabs", list: [1]}] |> table.print()
}
default_columns()
[{name: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}] |> table.print()
proc captured() [] -> Unit {
  var rows = [{name: "before"}]
  rows |> table.print(columns: { rows = [{name: "after"}]; ["name"] })
}
captured()
