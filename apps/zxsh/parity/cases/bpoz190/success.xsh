# Origin: XSH tests/xsh/stdlib/unix_process.xsh, exec stdio flush.
print "before stdout"
eprint "before stderr"
let command = process.command_argv(p"/bin/sh", ["discarded", "-c", "printf '%s\\n' \"$0\"; printf 'child stderr\\n' >&2; exit 23"])
let environment: Map[Str, Str] = {}
unix.exec_env(command, environment)?
print "must not return"
