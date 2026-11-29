pure maybe(flag, value) { if flag { value } else { null } }
let first = maybe(true, "kept")
let second = maybe(false, "lost")
assert (first ?? "fallback") == "kept"
assert (second ?? "fallback") == "fallback"
