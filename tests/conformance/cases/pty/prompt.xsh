# origin: XSH 88c37ad:tests/core_compat_extra/pty.rs::cp_update_older_prompt_yes
# Ported observation: an interactive prompt through the terminal, answered by
# the driver, followed by the reply the child writes back.
print "Name: "
io.flush_stdout()?
let name = io.stdin_text()?.trim()
print f"hello {name}"
io.flush_stdout()?
time.sleep(1s)?
