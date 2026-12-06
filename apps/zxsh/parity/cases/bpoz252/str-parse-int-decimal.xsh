pure parse(text: Str) -> Result[Int] {
  let value = text.parse_int_decimal()?
  Ok(value / 2)
}

for text in ["42", "0", "007", "", " 5", "+5", "-5", "0x10", "1_000", "9223372036854775807", "9223372036854775808", "12a"] {
  match text.parse_int_decimal() {
    Ok(value) => print "ok ${value}"
    Err(failure) => print "err ${failure.message}"
  }
  match parse(text) {
    Ok(value) => print "propagated ${value}"
    Err(failure) => print "propagated err ${failure.message}"
  }
}
if let Ok(count) = "3".parse_int_decimal() {
  print "count ${count}"
}
let digits = "12 rest"
print ${digits.byte_slice(0, length: 2).parse_int_decimal()?}
