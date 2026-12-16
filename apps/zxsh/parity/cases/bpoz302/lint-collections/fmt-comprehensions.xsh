let items: List[Str] = []
let skipped = false
var names: List[Str] = [
  item
  for item in items
  if item != ""
  if item != "-"
  if ! skipped
]
let buckets = [{key: "pkg", items: ["one"]}]
var by_key: Map[List[Str]] = {bucket.key: bucket.items for bucket in buckets}
