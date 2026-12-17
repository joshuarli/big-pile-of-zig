use enum_constructor_module as keys

enum Local { Text(Str), Empty }
type Entry = {keys: List[keys.Key], local: Local, label: Str}
const entries: List[Entry] = [
  {keys: [keys.Text("q"), keys.Text("Q"), keys.Up], local: Text("a"), label: "q"},
  {keys: [keys.Up], local: Empty, label: "up"},
]
assert entries.len() == 2
let first = entries[0]
match first.keys[0] {
  keys.Text(text) => assert text == "q"
  keys.Up => exit 1
}
match first.local {
  Text(text) => assert text == "a"
  Empty => exit 1
}
assert first.label == "q"
let second = entries[1]
assert second.keys.len() == 1
assert second.label == "up"
match second.local {
  Empty => {}
  Text(_) => exit 1
}
print "ok"
