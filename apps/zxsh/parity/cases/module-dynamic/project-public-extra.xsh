type Plugin = module { export let workers: Int }
p"plugin.xsh".write("##! Extra exports.\n## Worker limit.\nexport let workers: Int = 4\n## Public label.\nexport let label: Str = \"extra\"\n")
let plugin = module.load(p"plugin.xsh")?.require(Plugin)?
let name: Str = plugin.get("label")?.require()?
print $name
