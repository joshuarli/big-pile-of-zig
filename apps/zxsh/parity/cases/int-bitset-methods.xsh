pure low(value) { value.bit_or(mask: 1) }
pure high(value) { value.bit_or(2) }
let operations = [low, high]
var total = 0
for i in range(6) {
  total += operations[i % 2](4)
}
assert total == 33
assert 6.bit_and(3) == 2
assert 7.clear_bits(mask: 2) == 5
assert low(-2) == -1
