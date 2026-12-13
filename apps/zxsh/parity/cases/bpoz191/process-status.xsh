let plan = process.command_argv(p"/bpoz191-missing-command", ["missing"])
match process.run(plan) {
  Ok(_) => print "ok"
  Err(e) => print $e.status
}
