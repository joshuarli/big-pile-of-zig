p"n.xsh".write("export pure g() -> Int { 1 }\n")
p"m.xsh".write("##! M.\nuse n as dep\n## F.\nexport pure f() -> Int { dep.g() }\n")
let loaded = module.load(p"m.xsh")?
print "x"
