pure bytes_count(value: Bytes) -> Int { value.len() }
pure count(values) -> Int { let _ = bytes_count(values[0]); [item for item in values].len() }
assert count([b"one"]) == 1
