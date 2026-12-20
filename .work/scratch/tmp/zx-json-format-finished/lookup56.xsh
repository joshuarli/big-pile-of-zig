let values = [1]
let value = 2 * (values.get(1) ?? 9)
let unsafe = values.get(1, "wrong")
