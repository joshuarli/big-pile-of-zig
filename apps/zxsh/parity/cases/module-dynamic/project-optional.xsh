type ProjectionPlugin = module {
  export let workers: Int
  export optional let description: Str?
  export optional let maybe: Str?
  export pure increment(value: Int = 1) -> Int
}
p"plugin.xsh".write("##! Provides known exports for projection checking.\n## Parallel worker limit.\nexport let workers: Int = 4\nlet private_workers = 7\n## Returns the next integer.\nexport pure increment(value: Int = 1) -> Int { value + 1 }\n## A present nullable export.\nexport let maybe: Str? = null\n")
let plugin = module.load(p"plugin.xsh")?.require(ProjectionPlugin)?
const field = "workers"
let workers = plugin[field]
let increment = plugin.get("increment")?
assert workers == 4
assert increment.call(4) == 5
assert increment.call() == 2
assert plugin.get("maybe")? == null
test.error_kind(plugin.get("description"), "missing-field")
test.error_kind(plugin.get("private_workers"), "missing-field")
