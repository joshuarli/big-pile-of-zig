let plan = process.command_argv(p"/bin/cat", ["cat"], stdin: p"bpoz191-missing-input")
match process.run(plan) {
  Ok(_) => print "ok"
  Err(e) => print $e.kind
}
