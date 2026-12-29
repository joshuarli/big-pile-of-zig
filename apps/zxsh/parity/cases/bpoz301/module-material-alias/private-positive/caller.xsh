let root=process.script_path()?.parent

type DynamicPackage = module {
  export let name: Str
  export pure label(value: Str) -> Str
  export proc build(value: Str) -> Result[Unit, Error]
}
let checked = module.load(fp"{root}/package.xsh")?.require(DynamicPackage)?
let name: Str = checked.name
let rendered: Str = checked.label(name)
print ${rendered}
checked.build("built")?
