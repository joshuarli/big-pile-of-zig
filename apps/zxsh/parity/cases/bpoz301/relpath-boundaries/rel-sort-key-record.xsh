type Row={path:RelPath, stamp:Int}
let rows:List[Row]=[{path:"b",stamp:1},{path:"a",stamp:2}]
let ordered=rows |> sort-by .path |> collect()
print ${ordered[0].stamp} ${ordered[1].stamp}
