type Labeler = module { export pure z() -> Str, export pure a() -> Str }
p"helper.xsh".write("##! A module.\n## An unused export.\nexport pure label(value: Str) -> Str { value }\n")
let m = module.load(p"helper.xsh")?.require(Labeler)?
print ${m.a()}
