pure text_count(value: Str) -> Int { value.byte_len() }
pure paths(values) -> Result[List[Path]] { let _ = text_count(values[0]); [item as Path for item in values] }
let value: Map[Int, Str] = {}
let _ = paths(value)
