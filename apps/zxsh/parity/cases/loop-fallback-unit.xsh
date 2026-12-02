pure check(value: Int) -> Result[Unit, Str] {
  if value == 1 { Ok() } else { Err("different") }
}
for item in [1, 2, 1] {
  check(item) ?? { |_|
    continue
  }
  print $item
}
