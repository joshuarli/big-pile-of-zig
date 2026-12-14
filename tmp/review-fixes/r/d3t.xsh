proc discard() { map.empty()
  print "proc" }
pure keep() -> Int { map.empty()
  1 }
discard()
assert keep() == 1
