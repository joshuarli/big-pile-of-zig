const n = 2
match n {
  1 => print  "small"
  2 => print "small"
  else => print "big"
}
let label = match n {
  1 => [1,2]
  2 => [1, 2]
  else => []
}
print f"{label.len()}"
