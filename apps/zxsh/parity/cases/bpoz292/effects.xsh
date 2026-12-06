pure pty() -> Result[Int] { return Ok(unix.open_pty()?.master) }
pure size() -> Result[Int] { return Ok(unix.window_size()?.rows) }
pure set_size() -> Result[Unit] { return unix.set_window_size(1, 1) }
pure name() -> Result[Str] { return unix.ttyname() }
pure controlling() -> Result[Str] { return unix.controlling_tty() }
pure foreground() -> Result[Int] { return unix.foreground_group() }
pure set_foreground() -> Result[Unit] { return unix.set_foreground_group(1) }
pure session() -> Result[Int] { return unix.tty_session() }
pure set_attrs(t: Record) -> Result[Unit] { return unix.set_tty_attrs(t) }
print "unreached"
