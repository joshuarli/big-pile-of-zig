pure lines(text) -> List[Str] { text.lines().extend(["sentinel"]) }
let _ = lines(b"x")
