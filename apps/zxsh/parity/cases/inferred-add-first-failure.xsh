pure add(value) { value + 1 }
pure sum(left, right) { add(left) + add(right) }
let invalid = sum(false, "bad")
