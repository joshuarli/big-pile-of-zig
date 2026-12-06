fp"input".write(b"\xc3\n")?
unix.redirect_fd(0, fp"input")?
let line = io.stdin_line()?
