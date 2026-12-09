p"m.xsh".write("##! M.\n## T.\nexport type T = Int\n## E.\nexport enum E { A, B }\n## F.\nexport pure f() -> Int { 1 }\n")
let loaded = module.load(p"m.xsh")?
print "x"
