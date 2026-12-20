pure g(v: Str) -> Int { v as Int }
proc call(v: Str) -> Int { defer { print cleanup }; g(v) }
let bad = try { call("xyz") }
assert bad is Err(_)
assert call("5") == 5
