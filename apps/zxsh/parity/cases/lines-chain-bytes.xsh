pure lines(text) -> List[Bytes] { text.lines().extend([b"sentinel"]) }
assert lines(b"x\ny") == [b"x", b"y", b"sentinel"]
