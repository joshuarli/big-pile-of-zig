type Padding = {offsets: List[Int]}
type Extra = {pad: Padding, label: Str}
type Header = {title: Str, ok: Bool}
type Entry = {meta: Header, id: Int}
type Api = module {
  export pure item() -> Entry
  export pure items() -> List[Entry]
  export pure checked() -> Result[Entry, Error]
  export pure all() -> Result[List[Entry], Error]
  export pure words() -> List[Str]
}
let child = module.load(Path(args[0]))?.require(Api)?
let row = child.item()
let rows = child.items()
let checked = child.checked()?
let all = child.all()?
print $row.meta.title
print ${rows[0].id}
print $checked.meta.ok
print ${all[0].meta.title}
print child.words().join(",")
