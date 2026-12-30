let data = io.stdin_bytes()?
var total = 0
for byte in data { total += byte }
assert total == 399441
