let paths:List[RelPath?]=["a",null]
let sorted=paths |> sort |> collect()
print ${sorted.len()}
