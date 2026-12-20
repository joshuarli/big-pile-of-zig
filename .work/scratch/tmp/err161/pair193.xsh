pure choose(label: Str, value) { value }
pure invoke(callback, label, value) { callback(label, value) }
let result = invoke(choose, false, 8)
