let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "cat; echo err >&2; exit 4"], p".", {}, b"from stdin", p"out.txt", p"err.txt")
let h = spawn plan?
let finished = process.wait_timeout([h], 5s)?
if let f = finished {
  print "${f.status.shell_code()?}"
}
print p"out.txt".read_text()?
print p"err.txt".read_text()?
