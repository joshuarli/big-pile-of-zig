pure truth(value: Any) -> Bool {
  match value {
    _ is Null => return false
    flag is Bool => return flag
    items is List[Any] => return items.len() > 0
    entries is Map[Any] => return entries.len() > 0
    else => return true
  }
}
assert !truth(null)
assert !truth(false)
assert truth([1])
assert truth({name: "Ada"})

pure mutate(values: List[Int], entries: Map[Any]) -> List[Any] {
  var list = values
  var result = entries
  list[list.len() - 1] = 3
  result["answer"] = list[0] + list[1]
  [list, result]
}
let values = [1, 2]
let entries: Map[Any] = {answer: 0}
let changed = mutate(values, entries)
print (json.encode(changed)?)
assert values[1] == 2
assert entries.get("answer")? == 0

error Named = Invalid(kind: Str, message: Str)
pure failure() -> Result[Str] { Err(Named.Invalid(kind: "custom-kind", message: "detail")) }
test.error_kind(failure(), "custom-kind")
