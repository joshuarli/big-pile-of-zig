type Api = module { export let workers: Int }
let module_path = p"value-contract-child.xsh"
module_path.write(r"""##! Exports an incompatible callable.
## Worker count as a callable.
export pure workers() -> Int { 4 }
""")
let api = module.load(module_path)?.require(Api)?
