type Api = module { export let workers: Int? }
let module_path = p"widened-module.xsh"
module_path.write(r"""##! A module with a definite worker count.
## The worker count.
export let workers: Int = 4
""")
let api = module.load(module_path)?.require(Api)?
let count: Int? = api.workers
assert count != null
print "widened"
