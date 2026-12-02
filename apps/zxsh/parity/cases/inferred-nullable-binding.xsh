pure hold(value) {
  let stored: Str? = value
  stored
}
pure required(value: Str) -> Int { value.byte_len() }
pure choose(value, optional: Bool) -> Int {
  if optional { let stored: Str? = value; 0 } else { required(value) }
}
type Row = {label: Str?}
let input: Row = {label: "optional"}
assert (hold("plain") ?? "missing") == "plain"
assert (hold(input.label) ?? "missing") == "optional"
assert (hold(null) ?? "missing") == "missing"
assert choose("plain", true) == 0
assert choose("plain", false) == 5
print "nullable binding matched"
