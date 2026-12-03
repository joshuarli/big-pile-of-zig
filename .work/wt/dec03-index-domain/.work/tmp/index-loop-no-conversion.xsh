pure bytes_count(value: Bytes) -> Int { value.len() }
pure count(values) -> Int { let _ = bytes_count(values[0]); [item for item in values].len() }
let value: Map[Int, Bytes] = {[0]: b"one"}
let _ = count(value)
