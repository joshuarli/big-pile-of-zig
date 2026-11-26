let root = p"inputs/raw"
let walked = fs.walk(root, gitignore: false, stat: false, hidden: false) |> map .name |> sort |> collect()
for name in walked {
  print $name
}
let listed = fs.children(root)? |> map .name |> collect()
print "children"
for name in listed {
  print $name
}
