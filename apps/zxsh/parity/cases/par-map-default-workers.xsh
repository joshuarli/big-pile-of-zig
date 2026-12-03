pure double(x: Int) -> Int { x * 2 }
let values = [1, 2, 3, 4] |> par-map { |item| double(item) }
print ${values[0]} ${values[1]} ${values[2]} ${values[3]}
