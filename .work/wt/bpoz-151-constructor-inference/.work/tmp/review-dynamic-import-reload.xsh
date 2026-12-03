type Labeler = module { export pure label(value: Str) -> Str }
p"part.xsh".write("##! A module.\n## Prefix.\nexport pure prefix() -> Str { \"old:\" }\n")
p"helper.xsh".write("##! A module.\nuse part as dep\n## Label.\nexport pure label(value: Str) -> Str { dep.prefix() + value }\n")
let old = module.load(p"helper.xsh")?.require(Labeler)?
p"part.xsh".write("##! A module.\n## Prefix.\nexport pure prefix() -> Str { \"new:\" }\n")
let new = module.load(p"helper.xsh")?.require(Labeler)?
print ${old.label("x")} ${new.label("x")}
