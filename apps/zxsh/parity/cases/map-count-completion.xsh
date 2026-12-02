pure complete_or_count(marker, items: List[Int]) -> Int {
  let ignored = items |> map { |item| return item } |> count
  let _ = marker
  ignored + 5
}
assert complete_or_count("empty", []) == 5
assert complete_or_count(17, [11, 12]) == 11
print "counted"
