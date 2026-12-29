let root=process.script_path()?.parent
let value = (module.load(fp"{root}/plugin.xsh")?).visible
print value.require(Str)?
