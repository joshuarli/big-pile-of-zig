assert "plain雪".ends_with("雪")
assert "plain".ends_with("")
assert "blue".ends_with("blu") == false
assert "".ends_with("x") == false
assert b"plain".ends_with(b"ain")
assert b"plain".ends_with(b"p") == false
