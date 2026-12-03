stream rows() [io] -> Stream[Int] { defer { print "closed" }; yield 1; yield 2 }
let source = rows()
for item in source { print $item; break }
for item in source { print $item }
print "done"
