run mkdir -p wk/b/c wk/a
run touch wk/a/f wk/b/c/g wk/z
for entry in fs.walk(p"wk", hidden: true)? |> sort-by .path { print "${entry.path.name()}" }
let kinds = fs.children(p"wk")? |> sort-by .path |> map { |e| e.kind }
print "${kinds.join(",")}"
let paths = fs.walk(p"wk")? |> sort-by .path
print "${paths.len()}"
