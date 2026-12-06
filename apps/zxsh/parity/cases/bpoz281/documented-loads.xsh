p"m.xsh".write("##! M.\n## F.\nexport pure f() -> Int { 1 }\n")
let loaded = module.load(p"m.xsh")?
print "x"
