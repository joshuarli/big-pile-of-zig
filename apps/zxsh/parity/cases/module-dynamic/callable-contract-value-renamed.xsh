type Quadrupling = module { export let quadrupler: pure(value: Int) -> Int }
p"renamed.xsh".write("##! Renamed.\npure quadruple(v: Int) -> Int { v * 4 }\n## The exported callable.\nexport let quadrupler = quadruple\n")
let loaded = module.load(p"renamed.xsh")?.require(Quadrupling)?
print ${loaded.quadrupler(3)}
