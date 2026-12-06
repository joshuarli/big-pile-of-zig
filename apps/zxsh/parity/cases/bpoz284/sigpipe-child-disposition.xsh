let pipeline = """{ yes; echo "status=$?" >&2; } | head -n1 >/dev/null"""
for action in ["default", "ignore", "default"] {
  process.set_signal_action("PIPE", action)?
  let captured = run.capture --text sh -c $pipeline ?
  let status = captured.stderr.trim().split("\n")
  print f"{action} {status[status.len() - 1]}"
}
process.set_signal_action("PIPE", "ignore")?
run sh -c $pipeline
let finished = process.run(process.command_argv("sh", ["sh", "-c", pipeline], p".", {}, b""))?
print f"process.run {finished.shell_code()?}"
