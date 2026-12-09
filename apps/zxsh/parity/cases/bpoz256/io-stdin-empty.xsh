print f"[{io.stdin_line()?}]"
print f"[{io.stdin_text()?}]"
proc read() [io] -> Result[Str] { io.stdin_text() }
print f"[{read()?}]"
