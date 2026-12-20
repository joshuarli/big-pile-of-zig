
type C = module { export pure take(s: Any) -> Int }
let m = module.load(Path(args[0]))?.require(C)?
let a: Any = 41
print m.take(a)
