pure total(items, count) {
  if count == 0 { 0 } else { items[0] + total(items, count - 1) }
}
pure weigh(items, count) {
  if count == 0 { 0.0 } else { items[0] * 0.5 + weigh(items, count - 1) }
}
let integers = total([1, 2, 3], 2)
let floats = weigh([1.0, 2.0], 2)
assert integers == 2
assert floats == 1.0
print $integers
print $floats
