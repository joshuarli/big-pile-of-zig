pure keep(value) { var local = value; local }
assert keep(42) == 42
assert keep("kept") == "kept"
