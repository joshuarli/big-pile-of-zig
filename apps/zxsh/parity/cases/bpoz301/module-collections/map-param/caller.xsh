let root = process.script_path()?.parent
let plugin = fp"{root}/plugin.xsh"
type M = module { export pure get(row: Map[Str,Int]) -> Int }
let m = module.load(plugin)?.require(M)?
let row: Map[Str,Int] = {a: 3}
print m.get(row)
