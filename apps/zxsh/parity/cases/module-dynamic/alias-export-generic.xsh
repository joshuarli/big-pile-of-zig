type Same = module { export pure same(value: Int) -> Int }
p"generic.xsh".write("##! Generic alias.\npure identity(value) { value }\n## The alias.\nexport let same = identity\n")
let loaded = module.load(p"generic.xsh")?.require(Same)?
print ${loaded.same(3)}
