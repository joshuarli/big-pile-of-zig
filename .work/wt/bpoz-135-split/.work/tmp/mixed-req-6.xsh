pure add(v) { v + 1 }
pure outer(x) { let _ = add("bad"); x }
let n = outer(false)
