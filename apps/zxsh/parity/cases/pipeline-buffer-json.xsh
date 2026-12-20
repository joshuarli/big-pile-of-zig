pure lines(marker, input) -> List[Any] { let _ = marker; input |> json.lines() }
pure stream_rows(input) -> List[Any] { input |> json.stream() }
let rows = lines(7, "{\"items\":[{\"id\":\"ok\"}],\"null\":null}\n\ntrue\n")
assert rows.len() == 2
assert json.get(rows[0], ["items", 0, "id"])? == "ok"
assert json.get(rows[0], ["null"])? == null
assert rows[1] == true
assert stream_rows("0\n\nfalse\n").len() == 2
print (json.encode(lines(7, "-0.0\n1e2\n"))?)
print (json.encode(stream_rows("-0.0\n1e2\n"))?)
