stream rows(value: Int = compute()) { yield value }
proc compute(value = rows(5) |> first()) -> Int { value ?? 0 }
let output = rows() |> collect()
print ${output[0]}
