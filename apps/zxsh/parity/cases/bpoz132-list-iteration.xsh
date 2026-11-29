pure f(value) { for item in [value] { let _ = item }; value }
assert f(42) == 42
assert f("kept") == "kept"
