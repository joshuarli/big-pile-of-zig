let plan = process.command_argv(p"/bin/cat", ["cat"], stdin: p"bpoz191-missing-input")
let result = process.run(plan)
if let Err(e) = result {
  print $e.kind
}
