let root = process.script_path()?.parent
let plugin = fp"{root}/plugin.xsh"
type Narrow = {name: Str}
type M = module { export pure get() -> Map[Str,Narrow] }
match module.load(plugin)?.require(M) { Ok(_) => print "accepted"; Err(e) => { assert e is MismatchedExport; print "refused" } }
