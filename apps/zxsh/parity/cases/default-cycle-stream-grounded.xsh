stream rows(value: Int = compute()) -> Stream[Int] { yield value }
proc compute(value = rows(5) |> first()) -> Int { value ?? 0 }
let fallback = rows() |> collect()
let supplied = rows(9) |> collect()
print ${fallback[0]} ${supplied[0]}

stream recursive_default(value = read_first()) -> Stream[Int] { yield value }
proc read_first(value = recursive_default() |> first()) -> Int { value ?? 0 }
let avoids_cycle = recursive_default(7) |> collect()
print ${avoids_cycle[0]}
