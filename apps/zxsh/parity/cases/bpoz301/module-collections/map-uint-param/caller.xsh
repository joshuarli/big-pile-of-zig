let root = process.script_path()?.parent
let plugin = fp"{root}/plugin.xsh"
type M = module { export pure get(row: Map[Str,Int]) -> UInt }
match module.load(plugin)?.require(M) { Ok(_) => print "accepted"; Err(e) => { assert e is MismatchedExport; print "refused" } }
