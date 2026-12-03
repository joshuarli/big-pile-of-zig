pure add(v) { v + 1 }
pure outer(x) { add("bad") + x }
let n = outer(false)
