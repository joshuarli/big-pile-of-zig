##! A module.
let prefix = "child:"
pure fallback() -> Str { prefix }
## A label.
export pure label(value: Str = fallback()) -> Str { value }
