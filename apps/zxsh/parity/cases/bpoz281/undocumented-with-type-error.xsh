p"m.xsh".write("export pure f() -> Int { \"s\" }\n")
let loaded = module.load(p"m.xsh")?
print "x"
