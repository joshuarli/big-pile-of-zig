let root=process.script_path()?.parent
let text = (module.load(fp"{root}/plugin.xsh")?).visible.require(Str)?
print $text
