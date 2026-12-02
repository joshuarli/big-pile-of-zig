proc quiet(flag: Bool, value: Str) -> Unit {
  if flag {} else { print $value }
}
quiet(false, "shown")?
