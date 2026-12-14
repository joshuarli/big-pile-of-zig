type Quadrupling = module { export let quadrupler: pure(value: Int) -> Int }
let loaded = module.load(p"/Users/josh/repos/big-pile-of-zig/.work/tmp/ca/q2.xsh")?.require(Quadrupling)?
print ${loaded.quadrupler(3)}
let f = loaded.quadrupler
print ${f(value: 5)}
