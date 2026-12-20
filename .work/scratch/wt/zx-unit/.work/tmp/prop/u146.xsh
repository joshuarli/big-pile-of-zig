pure f(value: Str) -> Int { value as Int }
let filtered = try { f("bad") }
if let Err(e) = filtered { print $e.kind $e.message }
