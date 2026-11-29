pure box(value) { [value] }
pure succeed(value) { Ok(value) }
pure named(value) { {value: value} }
let invalid_list: List[Str] = box(42)
let invalid_result: Result[Str] = succeed(42)
let invalid_field: Str = named(42).value
