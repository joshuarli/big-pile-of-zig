type Header = {title: Str}
type Entry = {meta: Header}
type Api = module { export pure item() -> Entry, export pure checked() -> Result[Entry, Error] }
let child = module.load(p"child.xsh")?.require(Api)?
let row = child.item()
print $row.meta.title
print json.encode(row)?
print json.encode(child.checked()?)?
