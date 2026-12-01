type Labeler = module { export pure label(value: Str) -> Str }
let loaded = module.load(p"missing.xsh")?.require(Labeler)?
print ${loaded.label(" ready ")}
