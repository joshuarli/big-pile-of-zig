for word in ["", "10", " 2", "NaN", "1e20", "inf", "0x10"] {
  if let Ok(value) = word.parse_float() { print (value) } else { print "invalid" }
}
for value in [-1.7, 1.25, 0.0, 1.0e30] {
  print (value.ceil() ?? 13)
}
print (2.0.pow(-3.0))
print (8.float())
for word in ["1_2.5", "___", "0x1p4", "1.2x"] {
  match word.parse_float() {
    Ok(value) => print (value)
    Err(failure) => print (failure.message)
  }
}
print (time.millis(-1)) (time.millis(250))
print (time.millis(ms: 41)) (2.0.pow(exp: -2.0))
