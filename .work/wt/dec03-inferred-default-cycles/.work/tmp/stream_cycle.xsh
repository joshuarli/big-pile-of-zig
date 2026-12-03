stream rows(value = compute()) -> Stream[Int] { yield value }
proc compute(value = rows() |> first()) -> Int { value ?? 0 }
let values = rows(5) |> collect()
print ${values[0]}
