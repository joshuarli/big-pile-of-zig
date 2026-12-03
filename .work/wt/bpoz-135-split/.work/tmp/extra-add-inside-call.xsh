pure add(value) { value + 1 }
pure pair(value) { add("bad") + add(value) }
let b = pair(false)
