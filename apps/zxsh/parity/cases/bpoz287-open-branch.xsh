error Sample = Missing
pure select(value: Result[Int, Sample], label) {
  if let Ok(found) = value { {label, found} } else { {label, found: 0} }
}
let value: Result[Int, Sample] = Err(Sample.Missing())
assert select(value, "left").found == 0
