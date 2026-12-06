tempdir dir {
  let fifo = fp"{dir}/fifo"
  fs.mkfifo(fifo, 0o600)
  let out = fp"{dir}/out"
  let err = fp"{dir}/err"
  let plan = process.command_argv(p"/bin/cat", ["cat", fifo.display()], dir, {}, b"", out, err)
  let child = spawn plan?
  fifo.write("through the fifo")
  let status = wait child?
  print f"status {status.exit_code()?}"
  print out.read_text()?
  print f"still a fifo {fs.stat(fifo)?.kind}"
}
