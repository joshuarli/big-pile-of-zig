for text in ["", "0X", "0_xf", "0x_1_0", "-9223372036854775808", "--9", "-+9", "--9223372036854775808", "_+4", "-_-4", "012"] {
  let parsed = text.parse_int()
  if let Ok(value) = parsed {
    print ${value}
  } else {
    if let Err(problem) = parsed { print ${problem.message} }
  }
}
