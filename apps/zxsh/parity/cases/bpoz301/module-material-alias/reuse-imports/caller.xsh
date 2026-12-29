let root=process.script_path()?.parent
type Plugin = module { export let value: Int }
for name in ["a","b","c","d","e"] {
  let plugin = module.load(fp"{root}/{name}.xsh")?.require(Plugin)?
  print ${plugin.value}
}
