pure unit() -> Unit { }
proc report(value: Result[Any]) [io] { print ${value is Ok(_)} }
report(unit())
