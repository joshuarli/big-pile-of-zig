type Api = module { export let workers: Int }
let module_path = p"value-contract-child.xsh"
module_path.write(r"""##! No worker count.
let hidden = 4
""")
let api = module.load(module_path)?.require(Api)?
