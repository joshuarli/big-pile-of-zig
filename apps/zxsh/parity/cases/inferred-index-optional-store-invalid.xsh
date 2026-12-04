pure pick(items, index: Int) -> Str? {
  var found: Str? = null
  if index < items.len() { found = items[index] }
  found
}
print "before"
let _ = pick([1, 2], 0)
