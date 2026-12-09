# Origin: XSH tests/xsh/stdlib/unix_process.xsh, environment replacement, and process_prims.xsh, Bytes values.
let command = process.command_argv("env", ["env"], env: {COMMAND_ONLY: "discard"})
let environment: Map[Str, Bytes] = {XSH_EXEC_VALUE: b"raw\xffvalue", PATH: b"/usr/bin"}
unix.exec_env(command, environment, null)?
