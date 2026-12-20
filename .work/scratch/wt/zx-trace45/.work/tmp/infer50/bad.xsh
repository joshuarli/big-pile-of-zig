pure change(items, key, value) { var local = items; local[key] = value; local }
let _ = change([1], 0, "wrong")
