type Plugin = module { export let workers: Int }
pure lookup(plugin: Plugin, marker) -> Result[Int] {
  let _ = marker
  plugin.get("workers")?
}
let module_path = p"module-parameter-child.xsh"
module_path.write(r"""##! A module with a worker count.
## Worker count.
export let workers: Int = 4
""")
let plugin = module.load(module_path)?.require(Plugin)?
module_path.write(r"""##! A module with a revised worker count.
## Worker count.
export let workers: Int = 7
""")
let again = module.load(module_path)?.require(Plugin)?
assert lookup(plugin, "marker")? == 4
assert lookup(again, 2)? == 7
print "resolved"
