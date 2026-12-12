let options = {seed: 4}
let shuffled = [10] |> shuffle(...options)
let display = {columns: ["name"]}
[{name: "row", age: 2}] |> table.print(...display)
print ${shuffled[0]}
