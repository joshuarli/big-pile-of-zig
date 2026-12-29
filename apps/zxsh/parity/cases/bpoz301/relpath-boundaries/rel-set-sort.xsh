let names:List[RelPath]=["b","a","c"]
let sorted=names |> sort-by .parent() |> collect()
print ${sorted[0]} ${sorted[1]} ${sorted[2]}
