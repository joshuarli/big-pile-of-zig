type Api = module { export proc current() [fs, error] -> Result[Path, Error] }
let api = module.load(p"cdwrite.xsh")?.require(Api)?
cd (p"subdir") {
  print api.current()?
} ?
print api.current()?
