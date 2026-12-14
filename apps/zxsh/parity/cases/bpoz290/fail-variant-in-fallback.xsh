error Input = Invalid(message: Str)
proc parse(text: Str) [error] -> Result[Int, Input] {
  let number = text.parse_int() ?? { |_| fail .Invalid("invalid integer") }
  Ok(number)
}
let good = parse("12")
let bad = parse("x")
print ${good?} ${bad is Err(_)}
