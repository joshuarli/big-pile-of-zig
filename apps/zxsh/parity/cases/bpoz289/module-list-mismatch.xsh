type Plugin = module {
  export pure keep(values: List[Int]) -> List[Int]
}
p"m.xsh".write("##! Strings.\n## Keep.\nexport pure keep(values: List[Str]) -> List[Str] { values }\n")
let loaded = module.load(p"m.xsh")?
print (loaded.require(Plugin) is Err(_))
