pure lines(data) -> List[Bytes] { [line for line in data.lines()] }
assert lines(b"x\ny") == [b"x", b"y"]
