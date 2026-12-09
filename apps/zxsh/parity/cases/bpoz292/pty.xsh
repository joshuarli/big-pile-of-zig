let pty = unix.open_pty()?
print ${pty.master > 2 and pty.replica > 2 and pty.master != pty.replica}
print ${pty.name.starts_with("/dev/")}
print ${unix.isatty(pty.replica)} ${unix.isatty(pty.master)}
print ${unix.ttyname(pty.replica)? == pty.name}
let size = unix.window_size(pty.replica)?
print f"{size.rows} {size.cols} {size.xpixel} {size.ypixel}"
unix.set_window_size(24, 80, fd: pty.replica)?
let resized = unix.window_size(fd: pty.master)?
print f"{resized.rows} {resized.cols} {resized.xpixel} {resized.ypixel}"
unix.set_window_size(rows: 30, cols: 100, xpixel: 7, ypixel: 9, fd: pty.master)?
let named = unix.window_size(pty.replica)?
print f"{named.rows} {named.cols} {named.xpixel} {named.ypixel}"
match unix.set_window_size(70000, 1, fd: pty.replica) {
  Ok(_) => print "rows: ok"
  Err(failure) => print f"rows: {failure.message}"
}
match unix.set_window_size(1, 2, xpixel: -1, fd: pty.replica) {
  Ok(_) => print "xpixel: ok"
  Err(failure) => print f"xpixel: {failure.message}"
}
let devnull = unix.open_fd(p"/dev/null")?
for entry in [{label: "devnull", fd: devnull}, {label: "-1", fd: -1}, {label: "2147483648", fd: 2147483648}, {label: "2147483647", fd: 2147483647}] {
  let fd = entry.fd
  let shown = entry.label
  match unix.window_size(fd) {
    Ok(_) => print f"window {shown}: ok"
    Err(failure) => print f"window {shown}: {failure.message}"
  }
  match unix.set_window_size(1, 1, fd: fd) {
    Ok(_) => print f"set window {shown}: ok"
    Err(failure) => print f"set window {shown}: {failure.message}"
  }
  match unix.ttyname(fd) {
    Ok(_) => print f"ttyname {shown}: ok"
    Err(failure) => print f"ttyname {shown}: {failure.message}"
  }
  match unix.foreground_group(fd) {
    Ok(_) => print f"foreground {shown}: ok"
    Err(failure) => print f"foreground {shown}: {failure.message}"
  }
  match unix.tty_session(fd) {
    Ok(_) => print f"session {shown}: ok"
    Err(failure) => print f"session {shown}: {failure.message}"
  }
}
match unix.foreground_group(pty.replica) {
  Ok(_) => print "foreground pty: ok"
  Err(failure) => print f"foreground pty: {failure.message}"
}
match unix.tty_session(pty.replica) {
  Ok(_) => print "session pty: ok"
  Err(failure) => print f"session pty: {failure.message}"
}
for pgid in [0, -5] {
  match unix.set_foreground_group(pgid, fd: pty.replica) {
    Ok(_) => print f"set foreground {pgid}: ok"
    Err(failure) => print f"set foreground {pgid}: {failure.message}"
  }
}
match unix.set_foreground_group(1, fd: devnull) {
  Ok(_) => print "set foreground null: ok"
  Err(failure) => print f"set foreground null: {failure.message}"
}
match unix.controlling_tty() {
  Ok(_) => print "controlling: ok"
  Err(failure) => print f"controlling: {failure.message}"
}
test.error_kind(unix.window_size(devnull), "unix-window-size")?
test.error_kind(unix.window_size(-1), "invalid-argument")?
test.error_kind(unix.set_window_size(1, 1, fd: devnull), "unix-set-window-size")?
test.error_kind(unix.ttyname(devnull), "unix-ttyname")?
test.error_kind(unix.foreground_group(devnull), "unix-foreground-group")?
test.error_kind(unix.tty_session(devnull), "unix-tty-session")?
test.error_kind(unix.set_foreground_group(0), "invalid-argument")?
test.error_kind(unix.set_foreground_group(1, fd: devnull), "unix-set-foreground-group")?
test.error_kind(unix.controlling_tty(), "unix-controlling-tty")?
unix.close_fd(devnull)?
unix.close_fd(pty.replica)?
unix.close_fd(pty.master)?
