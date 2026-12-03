let missing = module.load(p"absent.xsh")
test.error_kind(missing, "module-load")
p"invalid.xsh".write("##! A broken module.\n## Should return an Int.\nexport pure invalid() -> Int { true }\n")
let invalid = module.load(p"invalid.xsh")
test.error_kind(invalid, "module-load")
p"top-level.xsh".write("var forbidden = 1\n")
test.error_kind(module.load(p"top-level.xsh"), "module-check")
print "recovered"
