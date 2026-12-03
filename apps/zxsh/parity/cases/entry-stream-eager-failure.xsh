proc argument() [error] -> Result[Int] { assert false, "argument failed"; 5 }
stream rows(value: Int) [io] -> Stream[Int] { defer { print "closed" }; print "pulled"; yield value }
let source = rows(argument()?)
print "unreachable"
