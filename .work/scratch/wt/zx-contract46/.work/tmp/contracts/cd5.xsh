
type C = module { export pure take(s: Any) -> Int }
let m = module.load(Path(args[0]))?.require(C)?
let a: Any = "str"
print m.take(a)
