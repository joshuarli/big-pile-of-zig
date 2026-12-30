let data = io.stdin_bytes()?
var at = 0
var total = 0
while at < data.len() {
  total += data.byte_at(at) ?? 0
  at += 1
}
assert total == 399441
