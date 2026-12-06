# Origin: Rust XSH's Unix exec uses the host shell fallback for an executable without a shebang.
p"executable".write(r"""printf 'via shell: %s\n' "$1"
""")?
p"executable".chmod(0o755)?
let command = process.command_argv(p"./executable", ["executable", "argument"])
let environment: Map[Str, Str] = {}
unix.exec_env(command, environment, argv0: "custom", block_signals: [])?
