let entries = [{key: "a", values: [1, 2]}]
var values: Map[Int] = {}
for entry in entries {
  for value in entry.values {
    if value > 1 {
      values[entry.key] = value
    }
  }
}
