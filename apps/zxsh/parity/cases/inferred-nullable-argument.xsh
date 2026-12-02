type Item = {value: Int}
pure accepts(value: Item?) -> Int { let _ = value; 0 }
pure read(value) -> Int { let _ = accepts(value); value.value }
pure forward(value) { accepts(value) }
pure forward_named(value) { accepts(value: value) }
pure forward_splice(value) { accepts(@[value]) }
pure accepts_unsigned(value: UInt?) -> Int { let _ = value; 0 }
pure forward_unsigned(value) { accepts_unsigned(value) }
let present: Item? = {value: 11}
assert read({value: 7}) == 7
assert forward({value: 7}) == 0
assert forward(present) == 0
assert forward_named(null) == 0
assert forward_splice({value: 7}) == 0
assert forward_splice(null) == 0
assert forward_unsigned(7) == 0
assert forward_unsigned(null) == 0
print "nullable argument matched"
