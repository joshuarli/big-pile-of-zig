let rows = [{name: "b", size: 2}, {name: "a", size: 1}]
rows |> sort-by { |row| row.size } |> table.print(columns: ["name", "size"])
