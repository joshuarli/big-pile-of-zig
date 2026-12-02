pure pair(callback, value) { callback(value); callback(value); 2 }
pure ignore(value) -> Unit { let _ = value }
assert pair(ignore, 42) == 2
assert pair(ignore, "text") == 2
print "paired"
