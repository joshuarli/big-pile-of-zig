let part = [{name: "ok"}] |> map { .name } |> collect()
print ${part[0]}
