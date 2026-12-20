pure inc(value) -> Int { value + 1 }
pure apply(callback, value) { callback(value) }
let result = apply(inc, false)
