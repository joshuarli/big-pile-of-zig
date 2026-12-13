enum Event { Number(Int) }
match Number(-1) {
  Number(-1) => print "negative"
  else => print "other"
}
