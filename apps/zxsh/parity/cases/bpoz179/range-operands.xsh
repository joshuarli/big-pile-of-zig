proc bound(label: Str, value: Int) [io] -> Int {
  print $label
  return value
}
let values = range(bound("start", 2), bound("end", 5)).collect()
assert values == [2, 3, 4]
