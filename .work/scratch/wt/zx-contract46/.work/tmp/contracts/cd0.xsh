type C = module { export pure take(s: Any) -> Int }
let m = module.load(Path(args[0]))?.require(C)?
print m.take("s")
