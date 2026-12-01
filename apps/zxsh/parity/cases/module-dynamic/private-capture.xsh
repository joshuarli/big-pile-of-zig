type Labeler = module { export pure label(value: Str) -> Str }
p"helper.xsh".write("##! A dynamic module.\nlet prefix = \"label:\"\npure private_label(value: Str) { prefix + value.trim() }\n## Render a label.\nexport pure label(value: Str) -> Str { private_label(value) }\n")
let loaded = module.load(p"helper.xsh")?.require(Labeler)?
print ${loaded.label(" ready ")}
