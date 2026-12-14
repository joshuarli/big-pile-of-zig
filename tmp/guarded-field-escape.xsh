pure selected(value) { if value != null { value.x } else { "fallback" } }
assert selected(null) == "fallback"
