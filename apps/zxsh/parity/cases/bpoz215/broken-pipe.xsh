proc main(...argv: List[Str]) [fs, process, io, error] {
  if !argv.is_empty() {
    let events = unix.poll_fd(1, [])?
    assert "error" in events or "hangup" in events
    io.write_stdout_bytes(b"data")?
    assert io.flush_stdout() is Err(_)
    p"copied".write(b"data")?
    return
  }
  let exe = applet.current_exe()?
  let script = process.script_path()?
  let shell = [p"/bin/sh", p"-c", fp"mkfifo output; (exec 3<output) & reader=$!; exec 4>output; wait \"$reader\"; exec \"$1\" \"$2\" child >&4", p"broken-pipe", exe, script]
  let status = process.run(process.command_argv(shell[0], shell, timeout: 2s))?
  assert status.exit_code()? == 0
  assert p"copied".read_bytes()? == b"data"
}
