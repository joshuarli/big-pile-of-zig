type Plugin = module { export pure make(n: Int) -> Any }
let child = module.load(p"child.xsh")?.require(Plugin)?

let _ = utils.cache(child.make, [1])
