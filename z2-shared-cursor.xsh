stream rows() [io] -> Stream[Int] {
  defer { print "closed" }
  yield 1
  yield 2
}
let original = rows()
let alias = original
for item in alias { print $item; break }
for item in original { print $item }
