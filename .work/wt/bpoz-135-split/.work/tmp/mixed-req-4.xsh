pure add(v) { v + 1 }
pure outer(x) { let _ = add("bad"); x + 1 }
let n = outer(false)
