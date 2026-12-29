type Contract=module { export pure value()->Float }
let root=process.script_path()?.parent
let loaded=module.load(fp"{root}/plugin.xsh")?.require(Contract)?
print loaded.value()
