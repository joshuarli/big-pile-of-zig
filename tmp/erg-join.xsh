var calls = 0
proc separator_value() [] -> Str {
  calls += 1
  return ","
}
let absent: List[Str]? = null
let separator = separator_value()
let skipped = absent?.join(separator:)
let skipped_effect = absent?.join(separator_value())
print $calls
print (skipped ?? "absent")
print (skipped_effect ?? "absent")
