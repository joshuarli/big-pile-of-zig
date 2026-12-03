pure add(value) { value + 1 }
pure outer(x) { add("bad") + add(x) }
let b = outer(false)
