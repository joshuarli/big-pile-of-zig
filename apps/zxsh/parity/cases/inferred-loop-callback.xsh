pure sweep(items, callback) { for item in items { callback(item) }; items.len() }
pure ignore(value) -> Unit { let _ = value }
assert sweep([1, 2, 3], ignore) == 3
assert sweep(["a"], ignore) == 1
print "swept"
