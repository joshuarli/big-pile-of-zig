let names:List[RelPath]=["b","a","c"]
let sorted=names |> sort |> collect()
print ${sorted[0]} ${sorted[1]} ${sorted[2]}
