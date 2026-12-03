pure add(v) { v + 1 }
pure outer(x) { let _ = add("bad"); let _ = add(x); 0 }
let n = outer(false)
