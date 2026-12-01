stream bad() [] -> Stream[Int] { if false { defer { yield @[1] } }; yield 2 }
let _ = bad() |> collect
