# origin: XSH 88c37ad:tests/core_compat_extra/pty.rs::env_terminal_all_streams
# Ported observation: the child sees its standard output as a terminal.
print f"tty={unix.isatty(1)}"
io.flush_stdout()?
time.sleep(1s)?
