pure labels(command: List[Str]) {
  if let ["show", name, ..rest] = command {
    [name, @rest]
  } else { ["ignored"] }
}
for command in [["show", "a", "b"], ["other"], ["show"]] {
  print ${labels(command).join(separator: "/")} ${command is ["show", _, ..]}
}
var remaining = [1, 2]
while let [head, ..tail] = remaining {
  print $head
  remaining = tail
}
