pure add(value) { value + 1 }
pure outer(x) { add(value: x) }
let out = outer("bad")
