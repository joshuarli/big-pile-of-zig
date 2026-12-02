stream rows(values: List[Int]) [] -> Stream[Int] { yield @values }
proc main() [io] {
  var values = [1, 2, 3]
  for row in rows(values) {
    print f"row {row}"
    values = [99]
  }
  print f"original {values[0]}"
}
