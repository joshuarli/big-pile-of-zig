type Row = {label: Str?}
pure fallback(value) { value ?? "default" }
pure project(row) { row.label ?? "missing" }
pure forward(value) { fallback(value) }
pure fallback_number(value) { value ?? 19 }
pure check_original(value) {
  let _ = value ?? 0
  value == 1
}
proc number(flag: Bool) [error] -> Result[Int] {
  if flag { return 7 }
  fail "missing"
}
let present: Row = {label: "ready"}
let absent: Row = {label: null}
assert fallback(present.label) == "ready"
assert fallback("plain") == "plain"
assert fallback(null) == "default"
assert project(present) == "ready"
assert project(absent) == "missing"
assert forward(absent.label) == "default"
assert fallback_number(number(true)) == 7
assert fallback_number(number(false)) == 19
assert check_original(1)
assert !check_original(null)
print "fallback matched"
