let command = process.command_argv("sleep", ["sleep", "5"], timeout: 50ms)
let child = spawn command?
match wait child {
  Ok(_) => assert false
  Err(e) => print $e.message
}
assert wait child is Err(_)
