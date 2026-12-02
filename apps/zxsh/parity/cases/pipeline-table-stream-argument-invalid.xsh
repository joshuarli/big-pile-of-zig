proc show(rows) [] -> Unit { rows |> table.print() }
stream values() [] -> Stream[Int] { yield 1 }
show(values())
