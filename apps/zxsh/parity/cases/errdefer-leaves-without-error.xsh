for index in [1, 2, 3] {
  errdefer { print "loop" }
  continue when index == 1
  break when index == 2
}
print "end"
