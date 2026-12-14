for i in [1, 2, 3] {
  defer { print "d${i}" }
  if i == 2 { break }
}
print "end"
