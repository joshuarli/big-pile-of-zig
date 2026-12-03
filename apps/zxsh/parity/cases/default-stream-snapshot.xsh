stream rows(left: Int, right: Int = 0) [] -> Stream[Int] {
  yield left
  yield right
}
proc main() [io] {
  var source = 10
  let captured = rows(source, { source = 30; 20 })
  source = 40
  print $source
  for item in captured { print $item }
}
