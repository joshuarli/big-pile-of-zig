pure add(value) { value + 1 }
pure pass(value) { add(value) }
let out = pass("bad")
