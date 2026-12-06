fp"input".write("first\r\nsecond\n\nlast")?
unix.redirect_fd(0, fp"input")?
for _ in [1, 2, 3, 4, 5] {
  print f"[{io.stdin_line()?}]"
}
