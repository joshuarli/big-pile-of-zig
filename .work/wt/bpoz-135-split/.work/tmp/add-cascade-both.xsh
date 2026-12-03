pure add(value) { value + 1 }
pure outer(x) { add(x) + add(x) }
let b = outer(false)
