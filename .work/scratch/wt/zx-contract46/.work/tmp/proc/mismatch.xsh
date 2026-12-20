type Api = module { export proc build(root: Path) [fs, error] -> Result[Int, Error] }
let api = module.load(p"implementation.xsh")?.require(Api)?
print api.build(p".")?
