proc show(row) [] -> Unit { [row] |> table.print() }
let erased: Any = {name: "row"}
show(erased)
