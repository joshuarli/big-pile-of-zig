type Plugin = module {
  export pure triple(values: List[Int]) -> List[Int]
}
p"m.xsh".write("##! Numbers.\n## Triple.\nexport pure triple(values: List[Int]) -> List[Int] { [v * 3 for v in values] }\n")
let plugin = module.load(p"m.xsh")?.require(Plugin)?
let output = plugin.triple([1, 4])
print (output[0]) (output[1])
