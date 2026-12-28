let root = process.script_path()?.parent
let plugin = fp"{root}/plugin.xsh"
type Row = {name: Str, nums: Set[Int]}
type M = module { export pure echo(values: Map[Str,List[Row]]) -> Map[Str,List[Row]] }
let m = module.load(plugin)?.require(M)?
let values: Map[Str,List[Row]] = {a: [{name:"one", nums:set.from([2,3])}]}
let v = m.echo(values)
print ${v["a"][0].name}
print v["a"][0].nums.len()
