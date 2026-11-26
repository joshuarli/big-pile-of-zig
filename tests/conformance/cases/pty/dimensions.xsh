# origin: XSH 88c37ad:tests/core_compat_extra/pty.rs::env_terminal_dimensions
# Ported observation: the child reads the terminal window size repeatedly, so
# the driver can resize between two reads and observe the change.
for _ in [0, 1, 2, 3] {
  let size = unix.window_size()?
  print f"{size.rows} {size.cols}"
  io.flush_stdout()?
  time.sleep(200ms)?
}
