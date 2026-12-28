let root=process.script_path()?.parent
let raw=module.load(fp"{root}/plugin.xsh")?
print ${raw.visible.require(Str)?}
print ${raw.count.require(Int)?}
