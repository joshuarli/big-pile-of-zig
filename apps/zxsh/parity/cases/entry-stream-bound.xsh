proc argument() [io] -> Int { print "argument"; 7 }
stream rows(value: Int) [io] -> Stream[Int] {
  defer { print "closed" }
  print "pulled"
  yield value
  print "unreached"
  yield value
}
let cursor = rows(argument())
print "created"
for item in cursor { print $item; break }
print "done"
