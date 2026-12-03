proc mark(label: Str, item: Int) [io] -> Int {
  print $label
  item
}
stream rows(left: Int = mark("left", 1), right = mark("right", 2), maybe: Int? = mark("optional", 3)) [io] -> Stream[Int] {
  yield left + right
  yield maybe ?? 0
}
let _ = rows(right: mark("discarded supplied", 4))
let first = rows(maybe: null, right: mark("right supplied", 9))
let second = rows()
print created
for item in first { print $item }
for item in second { print $item }
