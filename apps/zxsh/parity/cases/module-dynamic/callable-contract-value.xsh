type Quadrupling = module { export let quadrupler: pure(value: Int) -> Int }
p"alias.xsh".write("##! Alias.\npure quadruple(value: Int) -> Int { value * 4 }\n## The exported callable.\nexport let quadrupler = quadruple\n")
p"declared.xsh".write("##! Declared.\n## The exported callable.\nexport pure quadrupler(value: Int) -> Int { value * 4 }\n")
let alias = module.load(p"alias.xsh")?.require(Quadrupling)?
print ${alias.quadrupler(3)}
let declared = module.load(p"declared.xsh")?.require(Quadrupling)?
print ${declared.quadrupler(value: 5)}
