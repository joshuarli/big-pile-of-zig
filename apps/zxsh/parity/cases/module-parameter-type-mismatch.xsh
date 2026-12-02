type Plugin = module { export let workers: Int }
pure lookup(plugin: Plugin) -> Result[Int] { plugin.get("workers")? }
let _ = lookup(42)
