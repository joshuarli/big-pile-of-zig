pure lines(text) -> List[Str] { text.lines().extend(["sentinel"]) }
assert lines("x\ny") == ["x", "y", "sentinel"]
