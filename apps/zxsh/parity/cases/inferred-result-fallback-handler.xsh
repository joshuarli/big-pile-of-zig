# The pinned full-inference-callables.xsh wrapper-handler consumer.
pure handled(value, backup) { value ?? { |error| backup } }
pure relay(value, backup) { handled(value, backup) }
pure item(value) { value ?? { . } }
let success: Result[Int, Str] = Ok(3)
let failure: Result[Int, Str] = Err("failure")
assert relay(success, 9) == 3
assert relay(failure, 9) == 9
let text_success: Result[Str, Str] = Ok("kept")
let text_failure: Result[Str, Str] = Err("recovered")
assert item(text_success) == "kept"
assert item(text_failure) == "recovered"
assert handled(text_success, "backup") == "kept"
assert handled(text_failure, "backup") == "backup"
