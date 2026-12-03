pure add(x) { x + 1 }
pure outer(x) { add(x) + 1 }
let b = outer("a")
