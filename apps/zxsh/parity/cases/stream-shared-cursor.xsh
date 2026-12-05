stream rows(label: Str) [io] -> Stream[Int] {
  defer { print f"closed {label}" }
  yield 1
  yield 2
}
let original = rows("early exit")
let alias = original
for item in alias { print $item; break }
for item in original { print "unexpected second pull" }

proc consume() [io] {
  let initial = rows("exhausted")
  let other = (initial)
  for item in initial { print $item }
  for item in other { print "unexpected replay" }
}
consume()
