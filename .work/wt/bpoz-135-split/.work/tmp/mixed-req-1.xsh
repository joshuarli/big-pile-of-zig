pure add(v) { v + 1 }
pure outer(x) { add(x) + add("bad") }
let n = outer(false)
