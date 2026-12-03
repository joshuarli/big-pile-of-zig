type Plugin = module { export pure render(value: Str) -> Str }
p"plugin.xsh".write("##! Callable plugin.\n## Formats an exported value.\nexport pure render(value: Str) -> Str { value }\n")
let plugin = module.load(p"plugin.xsh")?.require(Plugin)?
let format = plugin.get("render")?
print ${format(other: "one")}
