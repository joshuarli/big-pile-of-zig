enum State: Str { Ready = "ready", Absent = "absent" }
type Api = module { export pure current() -> State }
let child = module.load(p"enum208.xsh")?.require(Api)?
assert child.current() == Ready
