let root=process.script_path()?.parent
let raw=module.load(fp"{root}/plugin.xsh")?
let value = raw.value
assert value == null
print "null"
