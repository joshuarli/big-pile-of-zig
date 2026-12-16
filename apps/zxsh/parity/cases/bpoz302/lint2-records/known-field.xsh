# café
let row = {type: "file", value: null, in: 2}
let alias = row
let label = alias.get("type")?
let absent = row.get(field: "value")?
let unknown_consumer = row.get("type")?
let consumed = row.get("type")
let contextual: Str = row.get("type").context("wire")?
let missing = row.get("absent")
let recovered = row.get("type") ?? "none"
let commented: Str = row.get(
  # keep
  "type",
)?
let dynamic: Record = {}
let selected = dynamic.get("type")?.require(Str)?
print $label $unknown_consumer $contextual $recovered $commented $selected
