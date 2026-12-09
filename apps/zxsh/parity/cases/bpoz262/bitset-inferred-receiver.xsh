# Origin: tests/xsh/full-inference-callable-lists.xsh in Rust XSH 2c92eebef.
# An Int bitset method on an unannotated parameter infers the parameter as
# Int, and a list of such functions calls each one through an index.
pure low(value) { value.bit_or(1) }
pure high(value) { value.bit_or(2) }
let operations = [low, high]
var total = 0
for i in range(12) {
  total += operations[i % 2](4)
}
print $total
