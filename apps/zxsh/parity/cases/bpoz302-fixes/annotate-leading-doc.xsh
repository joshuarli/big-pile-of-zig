
##! Annotation fixture module.

let count=1
var names=["a", "b"]
let _ = process.command_argv("echo", ["ok"])
let data: Any = json.decode("{}")?
let row = {name: "demo"}
## Exposes a demonstration label.
export let label="demo"
proc local(input = Path(".")) {}
## Runs the entry.
export proc entry(flag = true) {}
