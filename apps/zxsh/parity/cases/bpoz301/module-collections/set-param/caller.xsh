let root = process.script_path()?.parent
let plugin = fp"{root}/plugin.xsh"
type M = module { export pure size(values: Set[Int]) -> Int }
let m = module.load(plugin)?.require(M)?
print m.size(set.from([1,2]))
