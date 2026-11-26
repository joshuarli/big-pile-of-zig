var out = ""
let prefix = system.parse_long_double(" \t-0x1.8p+2tail")?
out = out + f"prefix {prefix.consumed} {prefix.range_error}\n"
let invalid = system.parse_long_double("invalid")?
out = out + f"invalid {invalid.consumed}\n"
let nul = system.parse_long_double("1\0junk")?
out = out + f"nul {nul.consumed}\n"
let overflow = system.parse_long_double("1e99999")?
let underflow = system.parse_long_double("1e-99999")?
out = out + f"range {overflow.range_error} {underflow.range_error}\n"
let inputs = ["invalid", "nan", "-inf", "-2", "-0.1", "-0", "0.1", "2", "inf"]
var previous = ""
var ordered = true
for input in inputs {
  let key = (system.parse_long_double(input)?).order_key
  if previous >= key {
    ordered = false
  }
  previous = key
}
out = out + f"ordered {ordered}\n"
let negative_zero_key = (system.parse_long_double("-0")?).order_key
let positive_zero_key = (system.parse_long_double("0")?).order_key
out = out + f"zero-key {negative_zero_key == positive_zero_key}\n"
let tagged_nan_key = (system.parse_long_double("nan(foo)")?).order_key
let default_nan_key = (system.parse_long_double("-nan")?).order_key
out = out + f"nan-key {tagged_nan_key == default_nan_key}\n"
let decimal_one_key = (system.parse_long_double("1")?).order_key
let hex_one_key = (system.parse_long_double("0x1p0")?).order_key
out = out + f"hex-key {decimal_one_key == hex_one_key}\n"
let fixed = system.format_long_double("1.25tail", "f", precision: 2)?
out = out + f"fixed {fixed.text} {fixed.consumed}\n"
let negative_zero = system.format_long_double("-0", "f", precision: 1)?
out = out + f"negative-zero {negative_zero.text}\n"
let alternate = system.format_long_double("1", "g", alternate: true)?
out = out + f"alternate {alternate.text}\n"
let hex = (system.format_long_double("0.875", "a")?).text
let hex_value_key = (system.parse_long_double(hex)?).order_key
let decimal_value_key = (system.parse_long_double("0.875")?).order_key
out = out + f"hex-roundtrip {hex_value_key == decimal_value_key}\n"
test.error_kind(system.format_long_double("1", "%f"), "numeric-long-double")
test.error_kind(system.format_long_double("1", "f", precision: -1), "numeric-long-double")
test.error_kind(system.format_long_double("1", "f", precision: 2147483648), "numeric-long-double")
out = out + "errors checked\n"
p"effects/numeric-long-double.txt".write(out)
io.write_stdout(out)?
