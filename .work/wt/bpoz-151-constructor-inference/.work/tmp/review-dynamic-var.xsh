type Labeler = module { export pure label(value: Str) -> Str }
p"helper.xsh".write("##! A module.\nvar prefix = \"ok:\"\n## Label.\nexport pure label(value: Str) -> Str { prefix + value }\n")
let loaded = module.load(p"helper.xsh")?.require(Labeler)?
print ${loaded.label("yes")}
