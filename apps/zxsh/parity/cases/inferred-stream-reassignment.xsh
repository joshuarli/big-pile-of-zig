var opened = 0
var closed = 0
stream values(n: Int) -> Stream[Int] {
  opened += 1
  defer { closed += 1 }
  yield n
}
proc total_rows() [] -> Int {
  var rows = values(1)
  rows = values(7)
  var total = 0
  for item in rows { total += item }
  total
}
print ${total_rows()} $opened $closed
proc unused() [] {
  var rows = values(4)
  rows = values(5)
}
unused()
print $opened $closed
proc partial() [] {
  var rows = values(8)
  for item in rows { print $item; break }
  print $closed
  rows = values(9)
  for item in rows { print $item; break }
  print $closed
}
partial()
