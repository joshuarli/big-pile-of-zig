fp"input".write("one\ntwo\n")?
unix.redirect_fd(0, fp"input")?
print f"[{io.stdin_line()?}]"
print f"[{io.stdin_text()?}]"
print f"[{io.stdin_text()?}]"
print f"[{io.stdin_line() ?? "none"}]"
