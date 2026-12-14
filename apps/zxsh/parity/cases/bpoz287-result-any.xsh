pure success(result: Result[Any]) -> Bool { result is Ok(_) }
let result: Result[Any] = "7".parse_int()
assert result is Ok(_)
assert success("42".parse_int())
assert ! success("bad".parse_int())
