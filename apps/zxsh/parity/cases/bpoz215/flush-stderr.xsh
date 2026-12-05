proc main(...argv: List[Str]) [process, io, error] {
  if !argv.is_empty() {
    io.write_stderr("ready\n")?
    io.flush_stderr()?
    let data = io.stdin_read(1)?
    assert data == b"x"
    return
  }
  let exe = applet.current_exe()?
  let script = process.script_path()?
  let shell = [p"/bin/sh", p"-c", fp"mkfifo input; exec 3<>input; \"$1\" \"$2\" child <input 2>messages & child=$!; until test -s messages; do sleep .01; done; printf x >&3; wait \"$child\"; cat messages", p"flush-stderr", exe, script]
  let status = process.run(process.command_argv(shell[0], shell, timeout: 2s))?
  assert status.exit_code()? == 0
}
