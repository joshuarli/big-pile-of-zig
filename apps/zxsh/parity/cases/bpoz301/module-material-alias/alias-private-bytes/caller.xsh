type Contract=module { export pure value()->Bytes }
let root=process.script_path()?.parent
let loaded=module.load(fp"{root}/plugin.xsh")?.require(Contract)?
print loaded.value().utf8()?
