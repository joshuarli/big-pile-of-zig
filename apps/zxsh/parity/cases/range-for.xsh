proc bound(value: Int) [io] -> Int {
  print "bound" $value
  value
}

for item in range(bound(-1), bound(2)) {
  if item == 0 { continue }
  print $item
}
for item in range(-3) { print $item }
for item in range(2, 2) { print "unexpected" }
for item in range(164703072086692425) {
  print $item
  break
}
for item in range(9223372036854775807, 9223372036854775800) {
  print $item
  break
}
for item in range(9223372036854775806, 9223372036854775807) { print $item }
for item in range(-9223372036854775807, -9223372036854775807 - 1) { print $item }

pure total(limit: Int) -> Int {
  var sum = 0
  var end = limit
  for item in range(end) {
    end = 0
    sum += item
  }
  sum
}
print ${total(4)}
