p"m.xsh".write("export pure f() -> Int { 1 }\n")
let loaded = module.load(p"m.xsh")?
print "x"
