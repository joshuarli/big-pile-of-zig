# origin: XSH 88c37ad:tests/core_compat_extra/pty.rs::env_terminal_eot and
# env_terminal_forwarded_input_eot.
# Ported observation: canonical terminal input is delivered once the line is
# complete and the EOF character is sent.
let input = io.stdin_text()?.trim()
print f"read {input.byte_len()}"
io.flush_stdout()?
time.sleep(1s)?
