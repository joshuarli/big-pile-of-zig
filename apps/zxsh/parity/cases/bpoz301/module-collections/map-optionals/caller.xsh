type M = module { export pure copy_optional(values: Map[Int,List[Bytes]?]) -> Map[Int,List[Bytes]?] }
let root = process.script_path()?.parent
let plugin = fp"{root}/plugin.xsh"
let m = module.load(plugin)?.require(M)?
let input: Map[Int,List[Bytes]?] = {[1]:[b"yes"],[2]:null}
let out = m.copy_optional(input)
print ${(out[1] ?? []).len()}
print ${(out[2] ?? []).len()}
