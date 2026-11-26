let root = p"inputs/tree"
let names = fs.walk(root, gitignore: true, stat: false, hidden: false) |> map .name |> sort |> collect()
for name in names {
  print $name
}
