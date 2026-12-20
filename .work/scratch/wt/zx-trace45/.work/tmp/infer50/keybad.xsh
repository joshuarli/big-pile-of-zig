pure change(items, key, value) { var local = items; local[key] = value; local }
let _ = change({["s"]: 1}, "s", "wrong")
