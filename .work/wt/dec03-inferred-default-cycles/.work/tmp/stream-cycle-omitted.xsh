stream rows(value = compute()) -> Stream[Int] { yield value }
proc compute(value = rows() |> first()) -> Int { value ?? 0 }
let values = rows() |> collect()
print ${values[0]}
