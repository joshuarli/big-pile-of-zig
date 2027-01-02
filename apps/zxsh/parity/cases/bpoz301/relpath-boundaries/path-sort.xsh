let names:List[Path]=[p"b",p"a",p"c"]
let sorted=names |> sort |> collect()
print ${sorted[0]} ${sorted[1]} ${sorted[2]}
