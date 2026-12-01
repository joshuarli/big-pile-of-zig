stream rows() [io] -> Stream[Int] { defer { print "closed" }; yield 1; yield 2 }
proc main() [io] {
  let source = rows()
  for item in source { print $item; break }
  print "again"
  for item in source { print $item }
}
