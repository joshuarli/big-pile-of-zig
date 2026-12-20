type Plugin = module { export pure make(n: Int) -> Any }
type Narrow = module { export pure make(n: Int) -> Int }
proc load_data(n: Int) -> Any { module.load(Path(args[0]))?.require(Plugin)?.make(n) }
assert module.load(Path(args[0]))?.require(Narrow) is Err(_)
let old = load_data(1)
Path(args[0]).write("##! Second.\ntype Row = {fresh: Int}\n## Concrete result.\nexport pure make(n: Int) -> Row { {fresh: n} }\n")?
let child = module.load(Path(args[0]))?.require(Plugin)?
let cached = utils.cache(child.make, [2])
print json.encode(utils.cache(child.make, [2]))?
print json.encode(child.make(3))?
print json.encode(old)?
print json.encode(cached)?
