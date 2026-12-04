let source = p".work/tmp/zxsh-read-lines-case"
source.write("one\r\ntwo\nthree\r")
assert source.read_lines()? == ["one", "two", "three\r"]
source.write("")
assert source.read_lines()? == []
source.write(b"\xff")
match source.read_lines() {
  Ok(_) => assert false
  Err(error) => assert error.message == "file is not valid UTF-8 at byte 0"
}
print "read lines ok"
