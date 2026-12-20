type Header = {title: Str}
type Entry = {id: Any}
type Api = module { export pure all() -> Result[List[Entry], Error] }
let raw = module.load(p"child.xsh")?
print (raw.require(Api) is Ok(_))
