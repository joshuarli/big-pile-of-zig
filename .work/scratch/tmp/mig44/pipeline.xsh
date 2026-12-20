pure first(value: Int) -> Int { value + 1 }

pure second(prefix: Int, value: Int) -> Int { prefix + value }

pure third(value: Int) -> Int { value * 2 }

let final_value = first(2) |> second(10, value: _) |> third(_)
print $final_value
