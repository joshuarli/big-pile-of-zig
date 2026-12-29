let root = process.script_path()?.parent
let plugin = fp"{root}/plugin.xsh"
type Wide = {name: Str,rank:Int}
type M = module { export pure get(row: Map[Str,Wide]) -> Str }
match module.load(plugin)?.require(M) { Ok(_) => print "accepted"; Err(e) => { assert e is MismatchedExport; print "refused" } }
