proc number(label, text: Str) -> Int {
  if let Ok(parsed) = text.parse_int() {
    if parsed < 0 {
      eprint f"negative {label}"
      exit 4
    }
    parsed
  } else {
    eprint f"invalid {label}"
    exit 5
  }
}
let good = number("count", "12")
print $good
let bad = number("count", "x")
print "not reached"
