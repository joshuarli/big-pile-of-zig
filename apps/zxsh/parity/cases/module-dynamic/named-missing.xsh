type Labeler = module { export pure label(value: Str, prefix: Str = "contract") -> Str }
let loaded = module.load(p"helper.xsh")?.require(Labeler)?
print ${loaded.label(prefix: "named")}
