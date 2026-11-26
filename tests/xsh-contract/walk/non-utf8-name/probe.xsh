let root = p"inputs/raw"
let names = fs.walk(root, gitignore: false, stat: false, hidden: false) |> map .name |> sort |> collect()
for name in names {
  print $name
}
let matched = root.glob("*.txt")? |> map .relative_to(root).display() |> sort |> collect()
print "glob" (json.encode(matched)?)
