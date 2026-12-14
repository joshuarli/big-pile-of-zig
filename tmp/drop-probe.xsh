let a = [1, 2] |> drop(1)
let b = [1, 2] |> drop(0)
let c = [1, 2] |> drop(3)
let d = [1, 2] |> drop(-1)
print ${a.len()} ${b.len()} ${c.len()} ${d.len()}
