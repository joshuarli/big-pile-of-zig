proc main(...argv: List[Str]) [fs, process, env, io, error] {
  if !argv.is_empty() {
    if process.signal_action("PIPE")? == "default" {
      process.set_signal_action("PIPE", "default")?
    }
    if let Err(failure) = io.write_stdout("not a tty\n") {
      io.write_stderr(f"write: {failure.message}\n")?
      exit 3
    }
    if let Err(failure) = io.flush_stdout() {
      io.write_stderr(f"flush: {failure.message}\n")?
      exit 3
    }
    exit 1
  }
  let exe = applet.current_exe()?
  let script = process.script_path()?
  for trap in ["", "trap '' PIPE; "] {
    let line = f"rm -f output messages; mkfifo output; (exec 3<output) & reader=$!; exec 4>output; wait \"$reader\"; {trap}exec \"$1\" \"$2\" child >&4 2>messages"
    let shell = [p"/bin/sh", p"-c", fp"{line}", p"closed-stdout", exe, script]
    let status = process.run(process.command_argv(shell[0], shell, timeout: 5s))?
    if trap == "" {
      assert status.signaled()
      assert status.signal_number()? == 13
      assert p"messages".read_bytes()? == b""
    } else {
      assert status.exit_code()? == 3
      print p"messages".read_text()?
    }
  }
}
