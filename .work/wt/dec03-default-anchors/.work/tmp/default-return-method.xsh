proc choose(value = if true { return "12".parse_int()? } else { 4 }) -> Result[Int] { Ok(value) }
print ${choose()?}
