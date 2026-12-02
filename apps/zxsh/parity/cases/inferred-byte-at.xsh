pure at(value, index) { value.byte_at(index) ?? -1 }
pure first(value) { at(value, 0) }
assert first("é") == 195
assert at("é", 1) == 169
assert first(b"\xff") == 255
assert at(b"\xff", 1) == -1
assert at("text", -1) == -1
let one: UInt = 1
assert ("é".byte_at(one) ?? -1) == 169
print "byte access matched"
