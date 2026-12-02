pure parent(value) { value.parent() }
pure normalized(value) { value.normalize() }
pure forwarded(value) { parent(value) }
pure method_chain(value) { value.parent().normalize() }
pure applied_method(value) { parent(value.parent()) }
pure annotated(value) -> Path { value.parent() }
assert parent(p"/a/b") == p"/a"
assert forwarded(p"/a/b") == p"/a"
assert normalized(p"/a/./b/..") == p"/a"
assert method_chain(p"/a/./b") == p"/a"
assert applied_method(p"/a/b/c") == p"/a"
assert annotated(p"/a/b") == p"/a"
print "path methods matched"
