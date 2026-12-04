pure invalid(value: Int) -> Int { value }
proc apply(items, key: Int, action) { action(items[key])? }
let result = apply(["raw"], 0, invalid)
