let xs = [{severity: "b", path: "x", kind: "k", n: 3}, {severity: "a", path: "y", kind: "k", n: 1}, {severity: "b", path: "z", kind: "j", n: 2}]
let rows = xs |> sort-by f"{.severity}:{.path}:{.kind}"
for r in rows { print ${r.path} }
let g = xs |> group-by f"{.severity}!"
print ${g.len()} ${g[0].key}
let u = xs |> unique-by f"{.kind}"
print ${u.len()}
let c = xs |> sort-by ! (.n > 1)
print ${c[0].n}
