let root=process.script_path()?.parent
let raw=module.load(fp"{root}/plugin.xsh")?
let value = raw.visible
match value.require(Int) { Ok(_) => print "accepted"; Err(_) => print "refused" }
print value.require(Str)?
