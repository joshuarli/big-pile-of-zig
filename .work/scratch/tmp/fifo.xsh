let input = ["a", "b"]
let work = input.to_queue()
var seen: List[Str] = []
for item in work {
  seen += [item]
  if item == "a" { work.push("c") }
}
assert seen == ["a", "b", "c"]
assert input == ["a", "b"]
