let source = p".work/tmp/zxsh-stream-case"
source.write("first\r\nsecond\n")
let values = ["first", "second"]
var index = 0
for line in source.lines()? {
  assert line == values[index]
  index = index + 1
}
assert index == 2
source.write(b"a\xff\r\nb\n")
let bytes_values = [b"a\xff", b"b"]
index = 0
for line in source.bytes_lines()? {
  assert line == bytes_values[index]
  index = index + 1
}
assert index == 2
print "stream ok"
