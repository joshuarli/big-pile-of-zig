type AliasApi = module { export pure format(value: Str, prefix: Str = "label:") -> Str }
p"implementation.xsh".write("##! Callable implementation.\nlet captured = \"private:\"\n## Formats a value.\nexport pure render(value: Str, prefix: Str = \"label:\") -> Str { captured + prefix + value }\n")
p"api.xsh".write("##! Callable aliases.\nuse implementation\n## Public formatting alias.\nexport let format = implementation.render\n")
let loaded = module.load(p"api.xsh")?.require(AliasApi)?
print ${loaded.format(value: "one")} ${loaded.format("two", prefix: "item:")}
