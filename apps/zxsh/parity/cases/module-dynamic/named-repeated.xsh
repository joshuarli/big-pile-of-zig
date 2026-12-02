type Labeler = module { export pure label(value: Str) -> Str }
let loaded = module.load(p"helper.xsh")?.require(Labeler)?
print ${loaded.label("first", value: "second")}
