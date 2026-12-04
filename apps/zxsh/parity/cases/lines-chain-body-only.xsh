pure lines(text) -> List[Str] { text.lines().extend(["sentinel"]) }
pure first_length(data) -> Int {
  var length = 0
  for item in data.lines() { length = item.len(); break }
  length
}
pure convert(content: Bytes) -> Bytes { content }
pure render(data) -> List[Bytes] { [convert(data[0..1]) for item in data.lines()] }
