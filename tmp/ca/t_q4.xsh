type Quadrupling = module { export let quadrupler: pure(value: Int) -> Int }
let loaded = module.load(p"/Users/josh/repos/big-pile-of-zig/.work/tmp/ca/q4.xsh")?.require(Quadrupling)?
print ${loaded.quadrupler(3)}
