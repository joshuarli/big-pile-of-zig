pure keep(value) { value }
let declared: List[Null] = [null, null]
let inferred = [null, null]
assert declared == inferred
assert keep([null]) == [null]
assert keep([[null]]) == [[null]]
assert declared[0] == null
print declared.len()
pure select(names: List[Str]) -> List[Str?] {
  let values: List[Str?] = if names.is_empty() { [null] } else { [name for name in names] }
  values
}
assert select([])[0] == null
assert select(["named"])[0] == "named"
