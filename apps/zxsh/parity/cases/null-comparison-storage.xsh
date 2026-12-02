pure returned(value) -> Path? { if value != null { value } else { null } }
pure annotated(value) -> Bool {
  let checked: Path? = if value != null { value } else { null }
  checked != null
}
pure forwarded(value) -> Bool { annotated(value) }
pure untyped(value) -> Bool {
  let checked = if value != null { value } else { null }
  checked != null
}
let possible: Path? = p"/"
assert returned(p"/") == p"/"
assert returned(null) == null
assert annotated(possible)
assert !annotated(null)
assert forwarded(possible)
assert !forwarded(null)
assert untyped(p"/")
assert !untyped(null)
print "ok"
