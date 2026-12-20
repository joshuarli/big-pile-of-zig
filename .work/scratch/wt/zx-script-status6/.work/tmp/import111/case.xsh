type Labeled = module { export pure reported() -> Str }
let first = module.load(p"first.xsh")?.require(Labeled)?
print (first.reported())
