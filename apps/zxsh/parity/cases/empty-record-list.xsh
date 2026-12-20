let items = [{id: "VULN"}, {}]
print ${json.encode(items)?}
let obj: Map[Str, Any] = {items: [{id: "VULN"}, {}]}
print ${json.encode(obj)?}
var count = 0
for x in [{}, {packages: [null]}, {packages: [{name: 3, versions: []}]}] {
  print ${json.encode(x)?}
  count = count + 1
}
assert count == 3
