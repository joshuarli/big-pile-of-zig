type Api = module { export proc build(root: Path) [fs, error] -> Result[Path, Error] }
let api = module.load(p"implementation.xsh")?.require(Api)?
print api.build(p".")?
