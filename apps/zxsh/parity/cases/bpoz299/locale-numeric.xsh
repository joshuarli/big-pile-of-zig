for name in ["C", "POSIX", "en_US.UTF-8", "fr_FR.UTF-8", "de_DE.ISO8859-1"] {
  match system.locale_numeric_info(name) {
    Ok(info) => {
      io.write_stdout_bytes(bytes.concat([bytes.from_text(name + " ["), info.decimal_point, b"] [", info.thousands_separator, b"]\n"]))?
    }
    Err(failure) => print (name) (failure.message)
  }
  match system.locale_time_info(name) {
    Ok(info) => {
      for month in info.abbreviated_months { io.write_stdout_bytes(bytes.concat([month, b"\n"]))? }
    }
    Err(failure) => print (name) (failure.message)
  }
}
for name in ["", "no_SUCH.locale", "bad\"quote"] {
  if let Err(failure) = system.locale_numeric_info(name) { print (failure.message) }
  if let Err(failure) = system.locale_time_info(name) { print (failure.message) }
}
for text in ["1.5", "  -2e3xyz", "inf", "nan", "0x1p3", "1e99999", "", "abc", "1,5"] {
  let parsed = system.parse_long_double(text)?
  print (parsed.consumed) (parsed.range_error) (parsed.order_key)
}
for conversion in ["f", "F", "e", "E", "g", "G", "a", "A"] {
  let formatted = system.format_long_double("3.25", conversion)?
  print (formatted.text) (formatted.consumed) (formatted.range_error)
}
let precise = system.format_long_double("1.0000000000000000001", "f", 20)?
print (precise.text)
let alternate = system.format_long_double("2", "g", 3, true)?
print (alternate.text)
let nulled = system.format_long_double("2.5", "e", null)?
print (nulled.text)
for conversion in ["x", "", "ff"] {
  if let Err(failure) = system.format_long_double("1", conversion) { print (failure.message) }
}
if let Err(failure) = system.format_long_double("1", "f", -1) { print (failure.message) }
if let Err(failure) = system.format_long_double("1", "f", 4294967296) { print (failure.message) }
let unpadded = system.format_long_double("7", "f", 1, false)?
print (unpadded.text)
