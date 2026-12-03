pure codes(data) { collect { for byte in data { yield byte } } }
assert codes(b"\x00\xff") == [0, 255]
assert codes(b"") == []
var input = b"abc"
var count = 0
for value in input {
  input = b""
  count += value
}
assert count == 294
