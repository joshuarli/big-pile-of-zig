let root = p"inputs/tree"
print "hidden-false"
let hidden_off = fs.walk(root, gitignore: false, stat: false, hidden: false) |> map .name |> sort |> collect()
for name in hidden_off {
  print $name
}
print "hidden-true"
let hidden_on = fs.walk(root, gitignore: false, stat: false, hidden: true) |> map .name |> sort |> collect()
for name in hidden_on {
  print $name
}
