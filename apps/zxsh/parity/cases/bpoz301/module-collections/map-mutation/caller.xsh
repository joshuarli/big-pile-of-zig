type M = module { export pure update(values: Map[Str,Int]) -> Map[Str,Int] }
let root = process.script_path()?.parent
let plugin = fp"{root}/plugin.xsh"
let m = module.load(plugin)?.require(M)?
let input: Map[Str,Int] = {a:3}
let out = m.update(input)
print input["a"]
print out["a"]
print out["z"]
