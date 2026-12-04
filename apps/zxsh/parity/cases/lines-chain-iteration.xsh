pure first_length(data) -> Int {
  var length = 0
  for item in data.lines() { length = item.len(); break }
  length
}
assert first_length(b"abc\n") == 3
