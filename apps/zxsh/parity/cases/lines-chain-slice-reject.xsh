pure convert(content: Bytes) -> Bytes { content }
pure render(data) -> List[Bytes] { [convert(data[0..1]) for item in data.lines()] }
let _ = render("text")
