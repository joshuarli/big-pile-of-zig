proc main(...argv: List[Str]) [fs, process, env, io, error] {
  if !argv.is_empty() {
    if let Err(error) = unix.write_fd(1, b"x") {
      io.write_stderr(f"stdout missing: {error.message}\n")?
    }
    if let Err(error) = unix.write_fd(2, b"x") {
      io.write_stdout(f"stderr missing: {error.message}\n")?
    }
    return
  }
  let exe = applet.current_exe()?
  let script = process.script_path()?
  let _ = process.run(process.command_argv(p"/bin/sh", [p"sh", p"-c", p"exec \"$1\" \"$2\" child 1>&-", p"shell", exe, script]))?
  let _ = process.run(process.command_argv(p"/bin/sh", [p"sh", p"-c", p"exec \"$1\" \"$2\" child 2>&-", p"shell", exe, script]))?
}
