stream items() [io] -> Stream[Int] {
  defer { print "close" }
  print "pull"
  yield 1
  yield 2
  yield 1
}
let count = items() |> count()
print $count
let keyed = items() |> count { |item| item }
print ${keyed.get("1") ?? 0} ${keyed.get("2") ?? 0}
