type TextRow = {name: Str}
pure result_name(value) -> Result[Str, Str] { Ok(value?.name) }
pure captured_name(value) { try { value?.name } }
let source: Result[TextRow, Str] = Ok({name: "demo"})
let failure: Result[TextRow, Str] = Err("kept")
let expected_success: Result[Str, Str] = Ok("demo")
let expected_failure: Result[Str, Str] = Err("kept")
assert result_name(source) == expected_success
assert result_name(failure) == expected_failure
let optional: TextRow? = {name: "optional"}
let absent: TextRow? = null
let optional_name: Result[Str?] = captured_name(optional)
let caught_result: Result[Str, Str] = captured_name(source)
let expected_optional: Result[Str?] = Ok("optional")
let expected_absent: Result[Str?] = Ok(null)
assert optional_name == expected_optional
assert caught_result == expected_success
assert captured_name(absent) == expected_absent
assert captured_name(failure) == expected_failure
