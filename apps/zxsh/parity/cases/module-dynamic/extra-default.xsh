type Labeler = module { export pure label(value: Str) -> Str }
p"helper.xsh".write("##! A module.\n## Label.\nexport pure label(value: Str = \"callee\") -> Str { value }\n")
let loaded = module.load(p"helper.xsh")?.require(Labeler)?
print ${loaded.label("x")}
