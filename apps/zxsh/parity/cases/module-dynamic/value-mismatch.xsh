type Labeler = module { export pure label(value: Str) -> Str }
p"helper.xsh".write("##! A module.\n## Label.\nexport let label = 1\n")
let loaded = module.load(p"helper.xsh")?.require(Labeler)?
print ${loaded.label("x")}
