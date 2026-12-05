# Origin: XSH core/tests/support/uu-launch.xsh:27 and tests/xsh/stdlib/unix_process.xsh.
let command = process.command_argv(p"/bin/sh", [p"/bin/sh", p"-c", p"printf '%s' \"$0\""])
let environment: Map[Str, Bytes] = {}
unix.exec_env(environment: environment, argv0: "uu-test", command: command)?
