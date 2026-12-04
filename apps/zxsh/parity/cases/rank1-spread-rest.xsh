proc mark(label: Str, n: Int) [io] -> Int { print $label; n }
pure head(prefix, ...items: List[Int]) { prefix }
pure mix(numbers: NonEmpty[Int], other: List[Int], marker: Int, ...items: List[Int]) {
  numbers.first() + other.len() + marker + items[0]
}
pure generic(prefix, suffix, ...items: List[Int]) { prefix * 10 + suffix }
let named: Int = head(...{prefix: mark("prefix", 10)}, mark("rest", 3))
assert named == 10
assert generic(@[1], 2, 3) == 12
assert mix(@[[1], []], 3, 4) == 8
print "rest binding preserved"
