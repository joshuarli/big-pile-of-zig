pure echo_path(value: Path) -> Path { value }
let source: Path = "a//b"
let optional: Path? = "a//b"
assert source == "a//b"
assert "a//b" == source
assert echo_path("a//b") == source
assert optional == source
print $source
