type Plugin = module { export pure render(value: Str, suffix: Str = "!") -> Str }
p"plugin.xsh".write("##! Callable plugin.\nlet prefix = \"captured:\"\n## Formats an exported value.\nexport pure render(value: Str, suffix: Str = \"!\") -> Str { prefix + value + suffix }\n")
let plugin = module.load(p"plugin.xsh")?.require(Plugin)?
let format = plugin.get("render")?
let again = format
print ${format(value: "one")} ${again.call(suffix: "?", value: "two")}
let projected = ["three"] |> map(format)
print projected[0]
