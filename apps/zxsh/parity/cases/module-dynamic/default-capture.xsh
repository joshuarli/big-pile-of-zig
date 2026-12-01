type Labeler = module { export pure label(value: Str = "contract") -> Str }
p"helper.xsh".write("##! A module.\nlet prefix = \"child\"\npure get() -> Str { prefix }\n## Label.\nexport pure label(value: Str = get()) -> Str { value }\n")
let loaded = module.load(p"helper.xsh")?.require(Labeler)?
print ${loaded.label()}
