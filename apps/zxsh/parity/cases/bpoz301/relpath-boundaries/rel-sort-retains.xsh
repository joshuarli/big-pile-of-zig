let names:List[RelPath]=["b/a","a/b"]
let sorted:List[RelPath]=names |> sort |> collect()
print ${sorted[0].parent()}
