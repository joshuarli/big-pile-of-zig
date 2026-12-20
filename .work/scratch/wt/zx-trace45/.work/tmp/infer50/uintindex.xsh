pure replace(items, key, value) { var local = items; local[key] = value; local }
let key: UInt = 0
let changed = replace([1], key, 7)
print ${changed[0]}
