let root = process.script_path()?.parent
let plugin = fp"{root}/plugin.xsh"
type M = module { export pure get() -> Result[Map[Str,Int],Error] }
let m = module.load(plugin)?.require(M)?
print m.get()?["a"]
