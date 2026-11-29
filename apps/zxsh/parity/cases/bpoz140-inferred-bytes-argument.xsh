pure inferred(name) -> Bytes { bytes.from_text(name) }
assert inferred("hi") == b"hi"
print "ok"
