type Api = module { export optional let workers: Int }
let module_path = p"value-contract-child.xsh"
module_path.write(r"""##! Exports an incompatible worker count.
## The workers described as text.
export let workers: Str = "four"
""")
let api = module.load(module_path)?.require(Api)?
