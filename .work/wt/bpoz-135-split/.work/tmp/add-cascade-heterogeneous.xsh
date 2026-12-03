pure add(x) { x + 1 }
pure both(a,b) { add(a) + add(b) }
let x = both(false,"bad")
