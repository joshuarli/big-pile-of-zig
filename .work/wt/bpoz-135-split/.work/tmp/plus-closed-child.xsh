pure add(value) { value + 1 }
pure outer(value) { let _ = add("bad"); value }
let out = outer(7)
