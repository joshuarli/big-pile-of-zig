pure project(value) { {value: value}.value }
assert project(42) == 42
assert project("kept") == "kept"
