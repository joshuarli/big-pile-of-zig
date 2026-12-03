pure add(v) { v + 1 }
pure outer(x) { let _ = add("bad"); add(x) + add(x) }
let n = outer(false)
