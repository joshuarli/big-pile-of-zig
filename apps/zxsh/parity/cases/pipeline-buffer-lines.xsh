pure adapt(marker, input) { let _ = marker; input |> text.lines() }
assert adapt(7, "a\r\n\nb\r") == ["a", "", "b"]
assert adapt("opaque", "") == []
assert "end\r".lines() == ["end\r"]
