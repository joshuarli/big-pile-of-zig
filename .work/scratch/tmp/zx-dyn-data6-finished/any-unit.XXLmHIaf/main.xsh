type Plugin = module { export proc ready() [] -> Any }
let plugin = module.load(p"child.xsh")?.require(Plugin)?
let output = plugin.ready()
print json.encode(output)?
