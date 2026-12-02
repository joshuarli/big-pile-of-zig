type Api = exact module {
  export let workers: Int
  export optional let label: Str?
  export optional let absent: Str
  export let marker: Int
  export let title: Str
}
let module_path = p"value-contract-child.xsh"
module_path.write(r"""##! Published values.
## Worker count.
export let workers: Int = 4
## A present nullable value.
export let label: Str? = null
## A published constant.
export const marker: Int = 8
## A published title.
export const title: Str = "before"
""")
let api = module.load(module_path)?.require(Api)?
const field = "workers"
let projected: Int = api[field]
let fetched: Int = api.get("marker")?
assert api.label == null
assert api.get("label")? == null
assert api.get("absent") is Err(_)
print $projected $fetched
let retained: Str = api.get("title")?
module_path.write(r"""##! A replacement with the same signature.
## Worker count.
export let workers: Int = 7
## A published constant.
export const marker: Int = 9
## A new title.
export const title: Str = "after"
""")
let refreshed = module.load(module_path)?.require(Api)?
assert refreshed.workers == 7
assert refreshed.get("title")? == "after"
assert api.workers == 4
assert retained == "before"
