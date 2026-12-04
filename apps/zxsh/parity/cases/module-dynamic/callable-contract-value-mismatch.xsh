type Quadrupling = module { export let quadrupler: pure(value: Int) -> Int }
p"number.xsh".write("##! Number.\n## Not callable.\nexport let quadrupler = 3\n")
assert module.load(p"number.xsh")?.require(Quadrupling) is Err(is MismatchedExport)
let loaded = module.load(p"number.xsh")?.require(Quadrupling)?
print ${loaded.quadrupler(3)}
