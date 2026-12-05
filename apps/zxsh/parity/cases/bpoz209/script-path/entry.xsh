type Probe = module { export let observed: Str }
p"probe.xsh".write("##! Invocation probe.\n## The script operand seen by the initializer.\nexport let observed = process.script_path()?.display()\n")
let loaded = module.load(p"probe.xsh")?.require(Probe)?
print $loaded.observed
