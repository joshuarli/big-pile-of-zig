let xs = [{name: ".a", kind: "dir"}, {name: "b", kind: "file"}, {name: "c", kind: "dir"}]
let dirs_only = true
let shown = xs
  |> where ! .name.starts_with(".")
  |> where ! dirs_only or .kind == "dir"
  |> sort-by .name
print ${shown.len()} ${shown[0].name}
