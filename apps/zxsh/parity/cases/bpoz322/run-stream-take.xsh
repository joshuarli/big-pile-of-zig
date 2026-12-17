let rows = run.stream --text printf "a\nb\nc\n" |> take(2) |> collect()
print ${rows.join(",")}
let all = run.stream --text printf "x\ny\n" |> collect()
print ${all.join(",")}
