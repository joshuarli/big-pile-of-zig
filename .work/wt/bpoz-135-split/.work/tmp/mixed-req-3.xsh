pure add(v) { v + 1 }
pure outer(x) { let _ = add(x); add("bad") }
let n = outer(false)
