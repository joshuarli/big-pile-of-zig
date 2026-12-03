type Labeler = module { export pure label(value: Str) -> Str }
let loaded = module.load(p"bad-helper.xsh")?.require(Labeler)?
print ${loaded.label("x")}
