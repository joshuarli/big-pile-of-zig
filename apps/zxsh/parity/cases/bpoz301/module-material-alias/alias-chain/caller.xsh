type Contract=module { export let value: Int; export let other: Int; export pure captured()->Int }
let root=process.script_path()?.parent
let loaded=module.load(fp"{root}/plugin.xsh")?.require(Contract)?
print $loaded.value
print $loaded.other
print loaded.captured()
