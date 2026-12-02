type Entry = { name: Str? }
pure whole(value: Str) -> Str { value }
pure label(row: Entry) -> Str {
  guard let name = row.name else { return "missing" }
  name + "/" + row.name
}
assert label({name: null}) == "missing"
let present: Entry = { name: "ready" }
print $whole(label(present))
