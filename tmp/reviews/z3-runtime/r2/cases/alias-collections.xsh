var lists: List[List[Str]] = []
for n in range(3) {
  let one = [f"item-{n}"]
  lists += [one]
}
var first: List[Str] = lists[0]
first[0] = "changed"
print (lists[0][0]) (lists[1][0]) (lists[2][0]) (first[0])
var fields: Map[List[Str]] = {item: first}
let snapshot = fields
fields["item"] = ["updated"]
print (snapshot["item"][0]) (fields["item"][0])
