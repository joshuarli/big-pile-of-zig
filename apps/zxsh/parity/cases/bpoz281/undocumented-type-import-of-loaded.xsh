p"n.xsh".write("##! N.\nexport type T = Int\n")
p"m.xsh".write("##! M.\nuse n as dep\n## F.\nexport pure f() -> Int { 1 }\n")
let loaded = module.load(p"m.xsh")?
print "x"
