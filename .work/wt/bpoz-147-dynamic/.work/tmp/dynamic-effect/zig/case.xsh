type Labeler = module { export pure label(value: Str) -> Str }
p"helper.xsh".write("""
##! A dynamic module.
let prefix = "label:"
pure private_label(value: Str) { prefix + value.trim() }
## Render a label.
export pure label(value: Str) -> Str { private_label(value) }
""")
let loaded = module.load(p"helper.xsh")?.require(Labeler)?
print ${loaded.label(" ready ")}
