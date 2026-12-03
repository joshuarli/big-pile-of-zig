stream values() -> Stream[Int] { defer { print "closed" }; yield 1; yield 2 }
proc read(incoming: Stream[Int]) [io, error] {
  var rows = values()
  rows = incoming
  for n in rows { print $n; break }
  print "between"
  for n in incoming { print $n }
}
read(values())
