pure apply(callback, value) { callback(value) }
pure increment(value: Int) -> Int { value + 1 }
let incremented = apply(increment, "wrong")
