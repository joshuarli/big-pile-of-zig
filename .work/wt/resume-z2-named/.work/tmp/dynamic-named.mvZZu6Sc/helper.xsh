##! A module.
## Render a label.
export pure label(value: Str, prefix: Str = "child") -> Str { prefix + ":" + value }
