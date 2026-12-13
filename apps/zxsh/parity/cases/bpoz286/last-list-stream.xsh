stream values() [] -> Stream[Int] {
  defer { print "close" }
  print "first"
  yield 1
  print "next"
  yield 3
}
let list_value = [2, 4, 6] |> last()
let stream_value = values() |> last()
print ${list_value?} ${stream_value?}
