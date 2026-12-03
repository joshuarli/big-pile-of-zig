
##! A dynamic module.
let prefix = "label:"
pure private_label(value: Str) { prefix + value.trim() }
## Render a label.
export pure label(value: Str) -> Str { private_label(value) }
