pure inspect(data: Path) -> Int {
  var count = 0
  for item in data.lines() { count = count + item.byte_len() }
  count
}
