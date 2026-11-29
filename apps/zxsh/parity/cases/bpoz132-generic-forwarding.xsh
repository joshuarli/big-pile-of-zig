pure identity(value) { value }
pure wrap(value) { [identity(value)] }
assert wrap(42) == [42]
assert wrap("kept") == ["kept"]
