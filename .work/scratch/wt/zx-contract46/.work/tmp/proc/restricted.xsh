type Api = module { export proc alpha() [fs, error] -> Result[Path, Error] }
let api = module.load(p"two.xsh")?.require(Api)?
proc restricted() [error] -> Result[Path, Error] { api.alpha() }
print restricted()?
