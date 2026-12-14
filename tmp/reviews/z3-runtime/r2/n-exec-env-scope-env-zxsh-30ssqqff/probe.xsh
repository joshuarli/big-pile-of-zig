env ({ZV: "scoped"}) {
  let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "printf '%s\\n' \"\$ZV\""])
  let replacement: Map[Str, Str] = {ZV: "replaced"}
  unix.exec_env(plan, replacement)?
}
