type Labeler = module { export pure label(value: Str) -> Str }
p"helper.xsh".write("##! A module.\nlet prefix = \"old:\"\n## Label.\nexport pure label(value: Str) -> Str { prefix + value }\n")
let old = module.load(p"helper.xsh")?.require(Labeler)?
p"helper.xsh".write("##! A module.\nlet prefix = \"new:\"\n## Label.\nexport pure label(value: Str) -> Str { prefix + value }\n")
let new = module.load(p"helper.xsh")?.require(Labeler)?
print ${old.label("x")} ${new.label("x")}
