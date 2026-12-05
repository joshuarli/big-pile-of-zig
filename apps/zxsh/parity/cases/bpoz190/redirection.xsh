# Origin: XSH unix.exec_env applies the command's cwd and stdio before replacement.
p"child".mkdir()?
p"out".write("before\n")?
let command = process.command_argv(p"/bin/sh", ["sh", "-c", r"""cat; printf '%s\n' "${PWD##*/}" >&2"""], cwd: p"child", stdin: b"input\n", stdout: p"out", stdout_append: true)
let environment: Map[Str, Str] = {PATH: "/bin"}
unix.exec_env(command, environment)?
