let command = process.command_argv("/bin/echo", ["echo", "replaced"])
process.set_rlimit("nofile", soft: 5, hard: 20)?
unix.exec(command)?
