type Labeler = module { export pure label(value: Str = "contract") -> Str }
p"helper.xsh".write("##! A dynamic module.\n## Render a label.\nexport pure label(value: Str = \"callee\") -> Str { value }\n")
let loaded = module.load(p"helper.xsh")?.require(Labeler)?
print ${loaded.label()}
