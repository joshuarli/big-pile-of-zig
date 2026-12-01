type Labeler = exact module { export pure other(value: Str) -> Str }
p"helper.xsh".write("##! A dynamic module.\n## Render a label.\nexport pure label(value: Str) -> Str { value }\n")
let loaded = module.load(p"helper.xsh")?.require(Labeler)?
print ${loaded.other("x")}
