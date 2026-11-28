let text = "hello, world"
assert "world" in text
assert "moon" not in text
let probe = "lo, w"
if probe in text {
  print "found ${probe}"
}
print "\x41\u{263A}"
assert "x" in text, "missing x"
