pure apply(callback, value) { callback(value) }
pure bridge(callback, value) { apply(callback, value) }
pure identity(value) { value }
assert bridge(identity, "complete") == "complete"
assert bridge(identity, 42) == 42
print "pure"
