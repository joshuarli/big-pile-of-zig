type Plugin = module { export pure increment(value: Int = 1) -> Int }
p"plugin.xsh".write("##! An incompatible callable export.\n## Returns text instead of an integer.\nexport pure increment(value: Int = 1) -> Str { f\"{value}\" }\n")
let loaded = module.load(p"plugin.xsh")?
let result = loaded.require(Plugin)
let checked = result?
