
type C = module { export pure show(s: Str) -> Str }
let m = module.load(Path(args[0]))?.require(C)?
print m.show("ok")
