pure thin(value, depth: Int) {
  if depth > 0 { return thin(null, depth - 1) }
  value
}
proc walk(target, depth: Int) [error] {
  if depth > 0 { walk(null, depth - 1) }
  if let found = target { assert found.byte_len() == 4 }
}
assert thin("text", 2) == null
assert thin(42, 2) == null
assert thin(42, 0) == 42
if let kept = thin("text", 0) { print $kept }
walk("deep", 0)
walk("deep", 2)
print "walked"
