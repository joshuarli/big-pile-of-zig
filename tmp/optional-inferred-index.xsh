pure pick(items, index: Int) -> Str? {
  var found: Str? = null
  if index < items.len() { found = items[index] }
  found
}
assert pick(["a", "b"], 1) == "b"
assert pick(["a"], 3) == null
