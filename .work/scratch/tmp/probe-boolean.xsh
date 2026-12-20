pure predicate() -> Bool { false }
pure dynamic() -> Any { false }
proc wrapped() -> Result[Bool] { false }
proc wrapped_any() -> Result[Any] { false }
let _ = predicate()
let value = predicate()
let retried = retry [] { false }?
print f"{value} {dynamic().require(Bool)?} {wrapped()?} {wrapped_any()?.require(Bool)?} {retried}"
