##! Checked recursive initializer.
type Api = module { export let version: Int }
## Traverse the cycle.
export let version = module.load(p"checked.xsh")?.require(Api)?.version
