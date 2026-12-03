pure bytes_count(value: Bytes) -> Int { value.len() }
pure paths(values) -> Result[List[Path]] { let _ = bytes_count(values[0]); [item as Path for item in values] }
let value: Any = [b"one"]
let _ = paths(value)
