var calls = 0
proc fallback() [] -> Str { calls += 1; "fallback" }
proc select(value: Str?) [] -> Str {
  let available = value != null
  guard available else { return "missing" }
  value ?? fallback()
}
print ${select("ready")} $calls
