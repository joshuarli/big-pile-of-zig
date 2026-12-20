
type C = module { export pure takes(xs: Any) -> Int }
let m = module.load(Path(args[0]))?.require(C)?
print m.takes(["s"])
