var pulled = 0
stream values() -> Stream[Int] { pulled += 1; yield 1 }
proc keep(incoming: Stream[Int]) [] { var rows = values(); rows = incoming }
keep(values())
print $pulled
proc sum(incoming: Stream[Int]) [error] -> Result[Int] {
  var rows = values()
  rows = incoming
  var result = 0
  for n in rows { result += n }
  Ok(result)
}
print ${sum(values())?} $pulled
stream alias_values() -> Stream[Int] { defer { print "closed" }; yield 1; yield 2 }
proc read(incoming: Stream[Int]) [io, error] {
  var rows = alias_values()
  rows = incoming
  for n in rows { print $n; break }
  print "between"
  for n in incoming { print $n }
}
read(alias_values())
