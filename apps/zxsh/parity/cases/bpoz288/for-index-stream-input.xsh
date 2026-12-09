for i, char in "abc" {
  print $i $char
}
for i, entry in {a: 1} {
  print $i ${entry.key}
}
let letters = "abc" |> enumerate()
