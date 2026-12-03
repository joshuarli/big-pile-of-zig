type Plugin = module {
  export pure left() -> Str
  export pure right() -> Str
}
p"plugin.xsh".write("##! Callable plugin.\n## Left.\nexport pure left() -> Str { \"left\" }\n## Right.\nexport pure right() -> Str { \"right\" }\n")
let plugin = module.load(p"plugin.xsh")?.require(Plugin)?
let left = plugin.get("left")?
let right = plugin.get("right")?
let same = left
let again = plugin.get("left")?
print ${left == right} ${left == same} ${left == again}
print ${left()} ${right()}
