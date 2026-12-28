let root=process.script_path()?.parent
proc get(path: Path) [fs,error] -> Result[Str] {
  let raw=module.load(path)?
  raw.visible.require(Str)
}
let text=get(fp"{root}/plugin.xsh")?
print $text
